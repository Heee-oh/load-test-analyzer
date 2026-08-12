import Foundation

public struct RunProgress: Sendable, Equatable {
    public let message: String
    public let progress: Double

    public init(message: String, progress: Double) {
        self.message = message
        self.progress = progress
    }
}

public struct LoadTestOrchestrator: Sendable {
    private let metricsClient: SpringMetricsClient
    private let k6Runner = K6ProcessRunner()
    private let k6Parser = K6ResultParser()
    private let aggregator = SpringMetricsAggregator()
    private let aligner = TimeSeriesAligner()
    private let analyzer = BottleneckAnalyzer()
    private let reportGenerator = ReportGenerator()

    public init() { metricsClient = SpringMetricsClient() }

    init(metricsClient: SpringMetricsClient) { self.metricsClient = metricsClient }

    public func testConnection(
        _ configuration: SpringMetricsConfiguration
    ) async throws -> MetricTestConnectionResult {
        try validateMetricsConfiguration(configuration)
        return try await metricsClient.testConnection(configuration)
    }

    public func run(
        configuration: LoadTestConfiguration,
        progress: @escaping (RunProgress) -> Void = { _ in }
    ) async throws -> LoadTestRunResult {
        try validate(configuration)
        if configuration.springMetrics.enabled, configuration.springMetrics.required {
            progress(.init(message: "필수 Spring Metrics 연결을 확인하는 중", progress: 0))
            _ = try await testConnection(configuration.springMetrics)
        }

        let startedAt = Date()
        let runMonotonicStart = ProcessInfo.processInfo.systemUptime
        let runID = makeRunID(startedAt)
        let runDirectory = configuration.resultRootURL.appendingPathComponent(runID, isDirectory: true)
        let stepsDirectory = runDirectory.appendingPathComponent("steps", isDirectory: true)
        try FileManager.default.createDirectory(at: stepsDirectory, withIntermediateDirectories: true)

        var executions: [StepExecution] = []
        for (offset, targetRPS) in configuration.targetRPS.enumerated() {
            try Task.checkCancellation()
            let stepID = String(format: "%03d_%drps", offset + 1, targetRPS)
            let stepDirectory = stepsDirectory.appendingPathComponent(stepID, isDirectory: true)
            try FileManager.default.createDirectory(at: stepDirectory, withIntermediateDirectories: true)
            let baseProgress = Double(offset) / Double(configuration.targetRPS.count)
            progress(.init(message: "\(stepID): baseline 수집 중", progress: baseProgress))

            let phaseController = MetricsPhaseController(.baseline)
            let collectionTask: Task<MetricsCollectionResult, Never>?
            if configuration.springMetrics.enabled {
                let context = MetricsCollectorContext(
                    runID: runID,
                    stepID: stepID,
                    targetRPS: targetRPS,
                    runMonotonicStart: runMonotonicStart
                )
                collectionTask = Task {
                    await metricsClient.collect(
                        configuration: configuration.springMetrics,
                        context: context,
                        phaseController: phaseController
                    )
                }
            } else {
                collectionTask = nil
            }

            do {
                try await sleep(seconds: configuration.baselineDurationSeconds)
            } catch {
                collectionTask?.cancel()
                _ = await collectionTask?.value
                throw error
            }
            await phaseController.set(.load)
            progress(.init(
                message: "\(stepID): k6 load 실행 중",
                progress: baseProgress + 0.35 / Double(configuration.targetRPS.count)
            ))

            let processResult: K6ProcessResult
            do {
                processResult = try await k6Runner.run(
                    configuration: configuration,
                    targetRPS: targetRPS,
                    stepDirectory: stepDirectory
                )
            } catch {
                await phaseController.set(.cooldown)
                collectionTask?.cancel()
                _ = await collectionTask?.value
                throw error
            }

            await phaseController.set(.cooldown)
            progress(.init(
                message: "\(stepID): cooldown 수집 중",
                progress: baseProgress + 0.75 / Double(configuration.targetRPS.count)
            ))
            do {
                try await sleep(seconds: configuration.cooldownDurationSeconds)
            } catch {
                collectionTask?.cancel()
                _ = await collectionTask?.value
                throw error
            }
            collectionTask?.cancel()
            let collection = await collectionTask?.value ?? MetricsCollectionResult(
                samples: [], errors: [], discovery: nil
            )

            let springSummary = configuration.springMetrics.enabled
                ? aggregator.aggregate(
                    samples: collection.samples,
                    loadDurationSeconds: configuration.loadDurationSeconds,
                    primaryHikariPool: configuration.springMetrics.primaryHikariPool,
                    primaryServerURI: configuration.springMetrics.primaryServerURI
                )
                : SpringStepSummary()
            let timeseriesURL = stepDirectory.appendingPathComponent("timeseries.json")
            guard processResult.terminationStatus == 0
                    || FileManager.default.fileExists(atPath: timeseriesURL.path) else {
                throw LoadTestCoreError.k6Failed(exitCode: processResult.terminationStatus)
            }
            let k6Summary = try k6Parser.parse(
                timeseriesURL: timeseriesURL,
                targetRPS: targetRPS,
                loadStartedAt: processResult.startedAt,
                durationSeconds: configuration.loadDurationSeconds,
                exitCode: processResult.terminationStatus
            )
            let integrated = aligner.align(
                springSamples: collection.samples,
                k6Points: k6Summary.timeSeries,
                primaryHikariPool: configuration.springMetrics.primaryHikariPool,
                primaryServerURI: configuration.springMetrics.primaryServerURI
            )
            let combined = CombinedStepResult(
                stepIndex: offset + 1,
                stepID: stepID,
                k6: k6Summary,
                spring: springSummary
            )
            executions.append(.init(
                directory: stepDirectory,
                collection: collection,
                integrated: integrated,
                combined: combined
            ))
        }

        let analyzed = configuration.springMetrics.enabled
            ? analyzer.analyze(executions.map(\.combined), thresholds: configuration.thresholds)
            : executions.map(\.combined)
        let analyzedByID = Dictionary(uniqueKeysWithValues: analyzed.map { ($0.stepID, $0) })
        for execution in executions {
            guard let combined = analyzedByID[execution.combined.stepID] else { continue }
            try reportGenerator.writeStepArtifacts(
                collection: execution.collection,
                springSummary: combined.spring,
                combined: combined,
                integratedTimeSeries: execution.integrated,
                stepDirectory: execution.directory
            )
        }

        let metricsUnavailable = configuration.springMetrics.enabled
            && analyzed.allSatisfy { !$0.spring.springMetricsAvailable }
        let notice = metricsUnavailable
            ? "Spring Boot 메트릭을 수집하지 못했습니다. k6 결과 보고서는 정상 생성되지만 서버 내부 병목 분석은 제한됩니다."
            : nil
        let integratedByStep = Dictionary(uniqueKeysWithValues: executions.map {
            ($0.combined.stepID, $0.integrated)
        })
        let result = LoadTestRunResult(
            runID: runID,
            startedAt: startedAt,
            finishedAt: Date(),
            steps: analyzed,
            integratedTimeSeriesByStep: integratedByStep,
            metricsNotice: notice
        )
        progress(.init(message: "보고서와 그래프 생성 중", progress: 0.95))
        try reportGenerator.generateRunReport(
            result: result,
            integratedTimeSeries: integratedByStep,
            configuration: configuration,
            runDirectory: runDirectory
        )
        progress(.init(message: "완료: \(runDirectory.path)", progress: 1))
        return result
    }

    private func validate(_ configuration: LoadTestConfiguration) throws {
        guard FileManager.default.isExecutableFile(atPath: configuration.k6ExecutableURL.path) else {
            throw LoadTestCoreError.invalidConfiguration(
                "k6 실행 파일을 찾을 수 없습니다: \(configuration.k6ExecutableURL.path)"
            )
        }
        guard FileManager.default.fileExists(atPath: configuration.scriptURL.path) else {
            throw LoadTestCoreError.invalidConfiguration(
                "k6 JavaScript를 찾을 수 없습니다: \(configuration.scriptURL.path)"
            )
        }
        guard !configuration.targetRPS.isEmpty,
              configuration.targetRPS.allSatisfy({ $0 > 0 }) else {
            throw LoadTestCoreError.invalidConfiguration("RPS Step은 하나 이상의 양수여야 합니다.")
        }
        guard configuration.loadDurationSeconds.isFinite,
              configuration.loadDurationSeconds > 0 else {
            throw LoadTestCoreError.invalidConfiguration("Load 시간은 유한한 0초 초과 값이어야 합니다.")
        }
        guard configuration.baselineDurationSeconds.isFinite,
              configuration.cooldownDurationSeconds.isFinite,
              configuration.baselineDurationSeconds >= 0,
              configuration.cooldownDurationSeconds >= 0 else {
            throw LoadTestCoreError.invalidConfiguration("Baseline과 Cooldown 시간은 유한한 0초 이상 값이어야 합니다.")
        }
        if configuration.springMetrics.enabled {
            try validateMetricsConfiguration(configuration.springMetrics)
        }
    }

    private func validateMetricsConfiguration(_ configuration: SpringMetricsConfiguration) throws {
        guard ["http", "https"].contains(configuration.endpointURL.scheme?.lowercased() ?? "") else {
            throw LoadTestCoreError.invalidConfiguration("Metrics Endpoint는 http 또는 https URL이어야 합니다.")
        }
        guard configuration.endpointURL.user == nil, configuration.endpointURL.password == nil else {
            throw LoadTestCoreError.invalidConfiguration("Metrics Endpoint 인증 정보는 URL이 아니라 Secret HTTP Header로 입력하세요.")
        }
        guard (1...10).contains(configuration.scrapeIntervalSeconds) else {
            throw LoadTestCoreError.invalidConfiguration("Scrape Interval은 1초에서 10초 사이여야 합니다.")
        }
        guard configuration.connectionTimeoutSeconds.isFinite,
              configuration.requestTimeoutSeconds.isFinite,
              configuration.connectionTimeoutSeconds > 0,
              configuration.requestTimeoutSeconds > 0 else {
            throw LoadTestCoreError.invalidConfiguration("Connection/Request Timeout은 유한한 0초 초과 값이어야 합니다.")
        }
        let invalidHeader = configuration.headers.first {
            $0.name.contains("\n") || $0.name.contains("\r")
                || $0.value.contains("\n") || $0.value.contains("\r")
        }
        guard invalidHeader == nil else {
            throw LoadTestCoreError.invalidConfiguration("Custom HTTP Header에는 줄바꿈을 사용할 수 없습니다.")
        }
    }

    private func makeRunID(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date) + "-" + UUID().uuidString.prefix(8).lowercased()
    }

    private func sleep(seconds: Double) async throws {
        guard seconds > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}

private struct StepExecution: Sendable {
    let directory: URL
    let collection: MetricsCollectionResult
    let integrated: [IntegratedTimeSeriesPoint]
    let combined: CombinedStepResult
}
