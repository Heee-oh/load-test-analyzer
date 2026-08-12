import Combine
import Foundation
import LoadTestCore

@MainActor
final class LoadTestAnalyzerViewModel: ObservableObject {
    enum Tab: Hashable {
        case newTest
        case results
        case history
    }

    enum StatusKind {
        case info
        case success
        case warning
        case error
    }

    @Published var selectedTab: Tab = .newTest

    @Published var scriptPath = ""
    @Published var k6Path: String
    @Published var resultPath: String
    @Published var rpsStepsText = "10, 20, 50"
    @Published var loadDurationSeconds = 30.0
    @Published var baselineDurationSeconds = 10.0
    @Published var cooldownDurationSeconds = 5.0

    @Published var springMetricsEnabled = true
    @Published var endpointURLText = "http://127.0.0.1:9292/actuator/prometheus"
    @Published var scrapeIntervalSeconds = 2.0
    @Published var connectionTimeoutSeconds = 3.0
    @Published var requestTimeoutSeconds = 10.0
    @Published var metricsRequired = false
    @Published var saveRawScrapes = false
    @Published var headers: [HTTPHeader] = []
    @Published var primaryHikariPool = ""
    @Published var primaryServerURI = ""

    @Published var processCPUAverageThreshold = 75.0
    @Published var processCPUMaxThreshold = 85.0
    @Published var latencyIncreaseThreshold = 30.0
    @Published var hikariUtilizationThreshold = 90.0
    @Published var acquireAverageThreshold = 100.0
    @Published var gcOverheadThreshold = 5.0
    @Published var heapUsageThreshold = 80.0
    @Published var tomcatUtilizationThreshold = 90.0
    @Published var scrapeFailureRateThreshold = 20.0

    @Published private(set) var discovery: SpringMetricDiscovery?
    @Published private(set) var discoveryWarnings: [String] = []
    @Published private(set) var result: LoadTestRunResult?
    @Published private(set) var currentRunDirectoryURL: URL?
    @Published private(set) var isTestingConnection = false
    @Published private(set) var isRunning = false
    @Published private(set) var progress = 0.0
    @Published private(set) var statusMessage: String?
    @Published private(set) var statusKind: StatusKind = .info
    @Published private(set) var historyItems: [LoadTestHistoryItem] = []
    @Published private(set) var isLoadingHistory = false
    @Published private(set) var historyMessage: String?
    private var runTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var operationRedactor: SecretRedactor?
    private var verifiedSpringConnectionFingerprint: Int?

    init() {
        k6Path = K6ExecutableResolver.resolve()?.path ?? ""
        resultPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("LoadTestResults", isDirectory: true)
            .path
    }

    var canTestConnection: Bool {
        springMetricsEnabled && springConfigurationIsValid && !isTestingConnection && !isRunning
    }

    var canRun: Bool {
        !isRunning && !isTestingConnection
            && scriptSelectionIsValid
            && k6SelectionIsValid
            && resultDestinationIsValid
            && !selectedRPSSteps.isEmpty
            && timingsAreValid
            && thresholdsAreValid
            && (!springMetricsEnabled || springConfigurationIsValid)
    }

    var selectedRPSSteps: [Int] { (try? parseRPSSteps()) ?? [] }

    var estimatedRunDurationSeconds: Double {
        guard timingsAreValid else { return 0 }
        return Double(selectedRPSSteps.count)
            * (baselineDurationSeconds + loadDurationSeconds + cooldownDurationSeconds)
    }

    var scriptSelectionIsValid: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: expandedPath(scriptPath), isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    var k6SelectionIsValid: Bool {
        FileManager.default.isExecutableFile(atPath: expandedPath(k6Path))
    }

    var springConfigurationIsValid: Bool {
        (try? springConfiguration()) != nil
    }

    var hasCurrentSpringDiscovery: Bool {
        discovery != nil && verifiedSpringConnectionFingerprint == springConnectionFingerprint
    }

    var springEndpointIsValid: Bool {
        let value = endpointURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let endpoint = URL(string: value),
              let scheme = endpoint.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme)
            && endpoint.host != nil
            && endpoint.user == nil
            && endpoint.password == nil
    }

    var springTimeoutsAreValid: Bool {
        connectionTimeoutSeconds.isFinite && requestTimeoutSeconds.isFinite
            && connectionTimeoutSeconds > 0 && requestTimeoutSeconds > 0
    }

    var springHeadersAreValid: Bool {
        headers.allSatisfy {
            let name = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty
                && !name.contains("\n") && !name.contains("\r")
                && !$0.value.contains("\n") && !$0.value.contains("\r")
        }
    }

    var resultDestinationIsValid: Bool {
        let path = expandedPath(resultPath)
        guard !path.isEmpty else { return false }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
            return isDirectory.boolValue && FileManager.default.isWritableFile(atPath: path)
        }
        return writableExistingParent(of: URL(fileURLWithPath: path, isDirectory: true)) != nil
    }

    var historyRootURL: URL {
        let path = expandedPath(resultPath)
        return URL(fileURLWithPath: path.isEmpty ? "/" : path, isDirectory: true).standardizedFileURL
    }

    var thresholdsAreValid: Bool {
        let percentages = [
            processCPUAverageThreshold, processCPUMaxThreshold, hikariUtilizationThreshold,
            gcOverheadThreshold, heapUsageThreshold, tomcatUtilizationThreshold,
            scrapeFailureRateThreshold
        ]
        return percentages.allSatisfy { $0.isFinite && (0...100).contains($0) }
            && latencyIncreaseThreshold.isFinite && latencyIncreaseThreshold >= 0
            && acquireAverageThreshold.isFinite && acquireAverageThreshold >= 0
    }

    private var timingsAreValid: Bool {
        loadDurationSeconds.isFinite && loadDurationSeconds > 0
            && baselineDurationSeconds.isFinite && baselineDurationSeconds >= 0
            && cooldownDurationSeconds.isFinite && cooldownDurationSeconds >= 0
    }

    func addHeader() {
        headers.append(HTTPHeader())
    }

    func removeHeader(id: UUID) {
        headers.removeAll { $0.id == id }
    }

    func setStatus(_ message: String, kind: StatusKind = .info) {
        statusMessage = (operationRedactor ?? SecretRedactor(headers: headers)).redact(message)
        statusKind = kind
    }

    func testConnection() {
        guard canTestConnection else { return }

        do {
            let configuration = try springConfiguration()
            operationRedactor = SecretRedactor(headers: configuration.headers)
            isTestingConnection = true
            discovery = nil
            verifiedSpringConnectionFingerprint = nil
            discoveryWarnings = []
            primaryHikariPool = ""
            primaryServerURI = ""
            setStatus("Spring Boot 메트릭 endpoint에 연결하는 중입니다…")

            Task { [weak self] in
                do {
                    let connection = try await LoadTestOrchestrator()
                        .testConnection(configuration)
                    guard let self else { return }
                    self.discovery = connection.discovery
                    self.verifiedSpringConnectionFingerprint = self.springConnectionFingerprint
                    self.discoveryWarnings = connection.warnings.map(self.redacted)
                    self.isTestingConnection = false
                    self.setStatus(
                        "연결되었습니다. \(connection.discovery.availableMetricNames.count)개 metric을 발견했습니다.",
                        kind: .success
                    )
                    self.operationRedactor = nil
                } catch {
                    guard let self else { return }
                    self.isTestingConnection = false
                    self.setStatus(self.redacted(error.localizedDescription), kind: .error)
                    self.operationRedactor = nil
                }
            }
        } catch {
            setStatus(redacted(error.localizedDescription), kind: .error)
        }
    }

    func run() {
        guard canRun else { return }

        do {
            let configuration = try loadTestConfiguration()
            operationRedactor = SecretRedactor(headers: configuration.springMetrics.headers)
            isRunning = true
            progress = 0
            selectedTab = .newTest
            setStatus("부하테스트를 준비하는 중입니다…")

            runTask = Task { [weak self] in
                do {
                    let runResult = try await LoadTestOrchestrator().run(
                        configuration: configuration,
                        progress: { update in
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                self.progress = min(max(Double(update.progress), 0), 1)
                                self.setStatus(update.message)
                            }
                        }
                    )
                    guard let self else { return }
                    self.result = runResult
                    self.currentRunDirectoryURL = configuration.resultRootURL
                        .appendingPathComponent(runResult.runID, isDirectory: true)
                    self.isRunning = false
                    self.progress = 1
                    self.selectedTab = .results
                    self.setStatus("부하테스트와 분석이 완료되었습니다.", kind: .success)
                    self.refreshHistory()
                    self.operationRedactor = nil
                    self.runTask = nil
                } catch {
                    guard let self else { return }
                    self.isRunning = false
                    if error is CancellationError {
                        self.setStatus("부하테스트를 취소했습니다.", kind: .warning)
                    } else {
                        self.setStatus(self.redacted(error.localizedDescription), kind: .error)
                    }
                    self.operationRedactor = nil
                    self.runTask = nil
                }
            }
        } catch {
            setStatus(redacted(error.localizedDescription), kind: .error)
        }
    }

    func cancelRun() {
        guard isRunning else { return }
        setStatus("실행 중인 k6와 메트릭 수집을 중지하는 중입니다…", kind: .warning)
        runTask?.cancel()
    }

    func refreshHistory() {
        guard resultDestinationIsValid else {
            historyTask?.cancel()
            historyItems = []
            isLoadingHistory = false
            historyMessage = "기록을 찾으려면 유효한 결과 폴더를 먼저 지정하세요."
            return
        }
        let rootURL = historyRootURL
        historyTask?.cancel()
        isLoadingHistory = true
        historyMessage = nil
        historyTask = Task { [weak self] in
            do {
                let scan = try await Task.detached(priority: .utility) {
                    try LoadTestHistoryStore().scan(rootURL: rootURL)
                }.value
                try Task.checkCancellation()
                guard let self, self.historyRootURL == rootURL else { return }
                self.historyItems = scan.items
                self.isLoadingHistory = false
                self.historyMessage = scan.warnings.isEmpty
                    ? nil
                    : "손상되었거나 읽을 수 없는 기록 \(scan.warnings.count)개를 제외했습니다."
                self.historyTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                guard let self, self.historyRootURL == rootURL else { return }
                self.historyItems = []
                self.isLoadingHistory = false
                self.historyMessage = error.localizedDescription
                self.historyTask = nil
            }
        }
    }

    func openHistory(_ item: LoadTestHistoryItem) {
        let rootURL = historyRootURL
        historyTask?.cancel()
        isLoadingHistory = true
        historyMessage = "기록을 불러오는 중입니다…"
        historyTask = Task { [weak self] in
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try LoadTestHistoryStore().loadResult(for: item, rootURL: rootURL)
                }.value
                try Task.checkCancellation()
                guard let self, self.historyRootURL == rootURL else { return }
                self.result = loaded
                self.currentRunDirectoryURL = item.directoryURL
                self.isLoadingHistory = false
                self.historyMessage = nil
                self.selectedTab = .results
                self.historyTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                guard let self, self.historyRootURL == rootURL else { return }
                self.isLoadingHistory = false
                self.historyMessage = "기록을 열지 못했습니다: \(error.localizedDescription)"
                self.historyTask = nil
            }
        }
    }

    func updateHistory(_ item: LoadTestHistoryItem, title: String, notes: String) {
        guard !isRunning else {
            historyMessage = "테스트 실행 중에는 기록을 수정할 수 없습니다."
            return
        }
        let rootURL = historyRootURL
        historyTask?.cancel()
        isLoadingHistory = true
        historyMessage = "기록 정보를 저장하는 중입니다…"
        historyTask = Task { [weak self] in
            do {
                let updated = try await Task.detached(priority: .utility) {
                    try LoadTestHistoryStore().updateMetadata(
                        for: item,
                        rootURL: rootURL,
                        title: title,
                        notes: notes
                    )
                }.value
                try Task.checkCancellation()
                guard let self, self.historyRootURL == rootURL else { return }
                if let index = self.historyItems.firstIndex(where: { $0.id == updated.id }) {
                    self.historyItems[index] = updated
                }
                self.isLoadingHistory = false
                self.historyMessage = "기록 제목과 메모를 저장했습니다. 측정 결과는 변경되지 않았습니다."
                self.historyTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                guard let self, self.historyRootURL == rootURL else { return }
                self.isLoadingHistory = false
                self.historyMessage = "기록을 수정하지 못했습니다: \(error.localizedDescription)"
                self.historyTask = nil
            }
        }
    }

    func deleteHistory(_ item: LoadTestHistoryItem) {
        guard !isRunning else {
            historyMessage = "테스트 실행 중에는 기록을 삭제할 수 없습니다."
            return
        }
        let rootURL = historyRootURL
        historyTask?.cancel()
        isLoadingHistory = true
        historyMessage = "기록을 휴지통으로 이동하는 중입니다…"
        historyTask = Task { [weak self] in
            do {
                try await Task.detached(priority: .utility) {
                    try LoadTestHistoryStore().moveToTrash(item, rootURL: rootURL)
                }.value
                try Task.checkCancellation()
                guard let self, self.historyRootURL == rootURL else { return }
                self.historyItems.removeAll { $0.id == item.id }
                if self.result?.runID == item.record.runID {
                    self.result = nil
                    self.currentRunDirectoryURL = nil
                }
                self.isLoadingHistory = false
                self.historyMessage = "기록을 macOS 휴지통으로 이동했습니다."
                self.historyTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                guard let self, self.historyRootURL == rootURL else { return }
                self.isLoadingHistory = false
                self.historyMessage = "기록을 삭제하지 못했습니다: \(error.localizedDescription)"
                self.historyTask = nil
            }
        }
    }

    func loadTestConfiguration() throws -> LoadTestConfiguration {
        let scriptURL = try fileURL(from: scriptPath, label: "k6 JavaScript 파일")
        let k6URL = try fileURL(from: k6Path, label: "k6 실행 파일")
        let resultURL = try directoryURL(from: resultPath, label: "결과 폴더")
        let targetRPS = try parseRPSSteps()

        guard loadDurationSeconds.isFinite, loadDurationSeconds > 0 else {
            throw ValidationError.message("Load 시간은 유한한 0초 초과 값이어야 합니다.")
        }
        guard baselineDurationSeconds.isFinite, baselineDurationSeconds >= 0 else {
            throw ValidationError.message("Baseline 시간은 유한한 0초 이상 값이어야 합니다.")
        }
        guard cooldownDurationSeconds.isFinite, cooldownDurationSeconds >= 0 else {
            throw ValidationError.message("Cooldown 시간은 유한한 0초 이상 값이어야 합니다.")
        }

        return LoadTestConfiguration(
            k6ExecutableURL: k6URL,
            scriptURL: scriptURL,
            resultRootURL: resultURL,
            targetRPS: targetRPS,
            loadDurationSeconds: loadDurationSeconds,
            baselineDurationSeconds: baselineDurationSeconds,
            cooldownDurationSeconds: cooldownDurationSeconds,
            springMetrics: try springConfiguration(),
            thresholds: thresholds()
        )
    }

    func springConfiguration() throws -> SpringMetricsConfiguration {
        guard springMetricsEnabled else {
            return SpringMetricsConfiguration(
                enabled: false,
                endpointURL: URL(string: "http://127.0.0.1")!,
                scrapeIntervalSeconds: scrapeIntervalSeconds,
                connectionTimeoutSeconds: connectionTimeoutSeconds,
                requestTimeoutSeconds: requestTimeoutSeconds,
                required: false,
                saveRawScrapes: saveRawScrapes,
                headers: headers,
                primaryHikariPool: nil,
                primaryServerURI: nil
            )
        }

        let value = endpointURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard springEndpointIsValid, let endpoint = URL(string: value) else {
            throw ValidationError.message("Metrics Endpoint URL을 확인하세요.")
        }
        guard (1...10).contains(scrapeIntervalSeconds) else {
            throw ValidationError.message("Scrape Interval은 1초에서 10초 사이여야 합니다.")
        }
        guard springTimeoutsAreValid else {
            throw ValidationError.message("Connection/Request timeout은 유한한 0초 초과 값이어야 합니다.")
        }

        guard springHeadersAreValid else {
            throw ValidationError.message("Custom HTTP Header 이름과 줄바꿈 문자를 확인하세요.")
        }
        let configuredHeaders = headers.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        return SpringMetricsConfiguration(
            enabled: true,
            endpointURL: endpoint,
            scrapeIntervalSeconds: scrapeIntervalSeconds,
            connectionTimeoutSeconds: connectionTimeoutSeconds,
            requestTimeoutSeconds: requestTimeoutSeconds,
            required: metricsRequired,
            saveRawScrapes: saveRawScrapes,
            headers: configuredHeaders,
            primaryHikariPool: primaryHikariPool.isEmpty ? nil : primaryHikariPool,
            primaryServerURI: primaryServerURI.isEmpty ? nil : primaryServerURI
        )
    }

    func thresholds() -> AnalysisThresholds {
        AnalysisThresholds(
            processCPUAveragePercent: processCPUAverageThreshold,
            processCPUMaxPercent: processCPUMaxThreshold,
            latencyIncreasePercent: latencyIncreaseThreshold,
            hikariUtilizationPercent: hikariUtilizationThreshold,
            hikariPendingConsecutiveSamples: 2,
            acquireAverageMilliseconds: acquireAverageThreshold,
            acquireIncreaseMultiplier: 2,
            gcOverheadPercent: gcOverheadThreshold,
            heapUsagePercent: heapUsageThreshold,
            tomcatUtilizationPercent: tomcatUtilizationThreshold,
            scrapeFailureRatePercent: scrapeFailureRateThreshold
        )
    }

    private func parseRPSSteps() throws -> [Int] {
        let values = rpsStepsText
            .split { $0 == "," || $0 == " " || $0 == "\n" || $0 == "\t" }
            .compactMap { Int($0) }
            .filter { $0 > 0 }
        guard !values.isEmpty else {
            throw ValidationError.message("RPS Steps에 1 이상의 숫자를 입력하세요.")
        }
        let tokenCount = rpsStepsText.split {
            $0 == "," || $0 == " " || $0 == "\n" || $0 == "\t"
        }.count
        guard values.count == tokenCount else {
            throw ValidationError.message("RPS Steps는 쉼표로 구분된 정수만 사용할 수 있습니다.")
        }
        return values
    }

    private func fileURL(from path: String, label: String) throws -> URL {
        let normalizedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedPath.isEmpty else {
            throw ValidationError.message("\(label)을 선택하세요.")
        }
        return URL(fileURLWithPath: (normalizedPath as NSString).expandingTildeInPath)
    }

    private func expandedPath(_ path: String) -> String {
        (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }

    private var springConnectionFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(endpointURLText.trimmingCharacters(in: .whitespacesAndNewlines))
        hasher.combine(connectionTimeoutSeconds)
        hasher.combine(requestTimeoutSeconds)
        for header in headers {
            hasher.combine(header.name.trimmingCharacters(in: .whitespacesAndNewlines))
            hasher.combine(header.value)
            hasher.combine(header.isSecret)
        }
        return hasher.finalize()
    }

    private func writableExistingParent(of url: URL) -> URL? {
        var candidate = url.deletingLastPathComponent()
        while candidate.path != "/" {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory) {
                return isDirectory.boolValue && FileManager.default.isWritableFile(atPath: candidate.path)
                    ? candidate
                    : nil
            }
            candidate.deleteLastPathComponent()
        }
        return FileManager.default.isWritableFile(atPath: "/") ? candidate : nil
    }

    private func directoryURL(from path: String, label: String) throws -> URL {
        let url = try fileURL(from: path, label: label)
        return url
    }

    private func redacted(_ message: String) -> String {
        SecretRedactor(headers: headers).redact(message)
    }

    enum ValidationError: LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self {
            case .message(let message): return message
            }
        }
    }
}
