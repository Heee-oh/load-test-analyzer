import Foundation

public actor MetricsPhaseController {
    private var phase: MetricsPhase

    public init(_ phase: MetricsPhase) {
        self.phase = phase
    }

    public func set(_ phase: MetricsPhase) {
        self.phase = phase
    }

    public func current() -> MetricsPhase { phase }
}

public struct MetricsCollectorContext: Sendable {
    public let runID: String
    public let stepID: String
    public let targetRPS: Int
    public let runMonotonicStart: Double

    public init(runID: String, stepID: String, targetRPS: Int, runMonotonicStart: Double) {
        self.runID = runID
        self.stepID = stepID
        self.targetRPS = targetRPS
        self.runMonotonicStart = runMonotonicStart
    }
}

public struct MetricsCollectionResult: Sendable {
    public let samples: [SpringScrapeSample]
    public let errors: [SpringScrapeError]
    public let discovery: SpringMetricDiscovery?

    public init(
        samples: [SpringScrapeSample],
        errors: [SpringScrapeError],
        discovery: SpringMetricDiscovery?
    ) {
        self.samples = samples
        self.errors = errors
        self.discovery = discovery
    }
}

public struct SpringMetricsClient: @unchecked Sendable {
    private let parser = PrometheusTextParser()
    private let discoveryService = SpringMetricDiscoveryService()
    private let normalizer = SpringMetricsNormalizer()
    private let protocolClasses: [AnyClass]?

    public init() { protocolClasses = nil }

    init(protocolClasses: [AnyClass]) { self.protocolClasses = protocolClasses }

    public func testConnection(_ configuration: SpringMetricsConfiguration) async throws -> MetricTestConnectionResult {
        let session = makeSession(timeout: configuration.connectionTimeoutSeconds)
        defer { session.invalidateAndCancel() }
        let response = try await scrape(
            configuration,
            timeout: configuration.connectionTimeoutSeconds,
            session: session
        )
        guard response.statusCode == 200 else {
            throw LoadTestCoreError.metricsValidationFailed(
                "Spring Metrics endpoint가 HTTP \(response.statusCode)을 반환했습니다."
            )
        }
        let document = parser.parse(response.body)
        guard !document.samples.isEmpty else {
            throw LoadTestCoreError.metricsValidationFailed("Prometheus sample을 찾지 못했습니다.")
        }
        let discovery = discoveryService.discover(in: document)
        let snapshot = normalizer.normalize(document, discovery: discovery)
        let requiredValues: [(LogicalMetric, Double?)] = [
            (.processCPU, snapshot.processCPUPercent),
            (.heapUsed, snapshot.heapUsedBytes)
        ]
        let missing = requiredValues.compactMap { entry in
            let (logical, value) = entry
            return discovery.metricName(for: logical) == nil || value == nil
                ? logical.rawValue
                : nil
        }
        guard missing.isEmpty else {
            throw LoadTestCoreError.metricsValidationFailed(
                "필수 metric이 없거나 값이 유효하지 않습니다: \(missing.joined(separator: ", "))"
            )
        }
        var warnings = document.warnings.map { "line \($0.line): \($0.message)" }
        for logical in LogicalMetric.allCases where discovery.metricName(for: logical) == nil {
            warnings.append("N/A: \(logical.rawValue)")
        }
        return MetricTestConnectionResult(discovery: discovery, warnings: warnings)
    }

    public func collect(
        configuration: SpringMetricsConfiguration,
        context: MetricsCollectorContext,
        phaseController: MetricsPhaseController
    ) async -> MetricsCollectionResult {
        var samples: [SpringScrapeSample] = []
        var errors: [SpringScrapeError] = []
        var discovery: SpringMetricDiscovery?
        let redactor = SecretRedactor(headers: configuration.headers)
        let session = makeSession(timeout: configuration.requestTimeoutSeconds)
        defer { session.invalidateAndCancel() }

        while !Task.isCancelled {
            let cycleStarted = ProcessInfo.processInfo.systemUptime
            do {
                let response = try await scrape(
                    configuration,
                    timeout: configuration.requestTimeoutSeconds,
                    session: session
                )
                let receivedAt = Date()
                let receivedUptime = ProcessInfo.processInfo.systemUptime
                let receivedMonotonicElapsed = receivedUptime - context.runMonotonicStart
                let duration = receivedUptime - cycleStarted
                let phase = await phaseController.current()
                guard response.statusCode == 200 else {
                    let message = "HTTP \(response.statusCode)"
                    samples.append(failureSample(
                        context: context,
                        phase: phase,
                        timestamp: receivedAt,
                        monotonicElapsedTime: receivedMonotonicElapsed,
                        duration: duration,
                        statusCode: response.statusCode,
                        parseStatus: .httpError
                    ))
                    errors.append(.init(timestamp: receivedAt, phase: phase, message: message))
                    await sleepRemainder(configuration.scrapeIntervalSeconds, cycleStarted: cycleStarted)
                    continue
                }

                let document = parser.parse(response.body)
                guard !document.samples.isEmpty else {
                    samples.append(failureSample(
                        context: context,
                        phase: phase,
                        timestamp: receivedAt,
                        monotonicElapsedTime: receivedMonotonicElapsed,
                        duration: duration,
                        statusCode: response.statusCode,
                        parseStatus: .partial,
                        parseWarningCount: max(1, document.warnings.count)
                    ))
                    errors.append(.init(
                        timestamp: receivedAt,
                        phase: phase,
                        message: "Prometheus sample을 찾지 못했습니다."
                    ))
                    await sleepRemainder(configuration.scrapeIntervalSeconds, cycleStarted: cycleStarted)
                    continue
                }
                let discovered = discovery ?? discoveryService.discover(in: document)
                guard !discovered.mappings.isEmpty,
                      hasFiniteMappedSample(document, discovery: discovered) else {
                    samples.append(failureSample(
                        context: context,
                        phase: phase,
                        timestamp: receivedAt,
                        monotonicElapsedTime: receivedMonotonicElapsed,
                        duration: duration,
                        statusCode: response.statusCode,
                        parseStatus: .partial,
                        parseWarningCount: max(1, document.warnings.count)
                    ))
                    errors.append(.init(
                        timestamp: receivedAt,
                        phase: phase,
                        message: "지원하는 Spring Boot metric을 찾지 못했습니다."
                    ))
                    await sleepRemainder(configuration.scrapeIntervalSeconds, cycleStarted: cycleStarted)
                    continue
                }
                discovery = discovered
                let snapshot = normalizer.normalize(document, discovery: discovered)
                let parseStatus: ScrapeParseStatus = document.warnings.isEmpty ? .success : .partial
                if !document.warnings.isEmpty {
                    errors.append(.init(
                        timestamp: receivedAt,
                        phase: phase,
                        message: "Prometheus line parse warning이 \(document.warnings.count)개 발생했습니다."
                    ))
                }
                samples.append(SpringScrapeSample(
                    localTimestamp: receivedAt,
                    monotonicElapsedTime: receivedMonotonicElapsed,
                    testRunID: context.runID,
                    stepID: context.stepID,
                    targetRPS: context.targetRPS,
                    phase: phase,
                    scrapeDuration: duration,
                    httpStatus: response.statusCode,
                    parseStatus: parseStatus,
                    parseWarningCount: document.warnings.count,
                    metricValues: snapshot,
                    rawPrometheusScrape: configuration.saveRawScrapes
                        ? redactor.redact(response.body)
                        : nil
                ))
            } catch is CancellationError {
                break
            } catch {
                let failedAt = Date()
                let failedUptime = ProcessInfo.processInfo.systemUptime
                let failedMonotonicElapsed = failedUptime - context.runMonotonicStart
                let duration = failedUptime - cycleStarted
                let phase = await phaseController.current()
                let message = redactor.redact(error.localizedDescription)
                samples.append(failureSample(
                    context: context,
                    phase: phase,
                    timestamp: failedAt,
                    monotonicElapsedTime: failedMonotonicElapsed,
                    duration: duration,
                    statusCode: nil,
                    parseStatus: .transportError
                ))
                errors.append(.init(timestamp: failedAt, phase: phase, message: message))
            }
            await sleepRemainder(configuration.scrapeIntervalSeconds, cycleStarted: cycleStarted)
        }
        return MetricsCollectionResult(samples: samples, errors: errors, discovery: discovery)
    }

    private func scrape(
        _ configuration: SpringMetricsConfiguration,
        timeout: Double,
        session: URLSession
    ) async throws -> (statusCode: Int, body: String) {
        var request = URLRequest(url: configuration.endpointURL)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("text/plain; version=0.0.4", forHTTPHeaderField: "Accept")
        for header in configuration.headers {
            let name = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            request.setValue(header.value, forHTTPHeaderField: name)
        }
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LoadTestCoreError.metricsValidationFailed("HTTP 응답이 아닙니다.")
        }
        guard let body = String(data: data, encoding: .utf8) else {
            throw LoadTestCoreError.metricsValidationFailed("응답이 UTF-8 text가 아닙니다.")
        }
        return (httpResponse.statusCode, body)
    }

    private func makeSession(timeout: Double) -> URLSession {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        sessionConfiguration.timeoutIntervalForRequest = timeout
        sessionConfiguration.timeoutIntervalForResource = timeout
        sessionConfiguration.waitsForConnectivity = false
        if let protocolClasses { sessionConfiguration.protocolClasses = protocolClasses }
        return URLSession(configuration: sessionConfiguration)
    }

    private func hasFiniteMappedSample(
        _ document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> Bool {
        let mappedNames = Set(discovery.mappings.values)
        return document.samples.contains { mappedNames.contains($0.name) && $0.value.isFinite }
    }

    private func failureSample(
        context: MetricsCollectorContext,
        phase: MetricsPhase,
        timestamp: Date,
        monotonicElapsedTime: Double,
        duration: Double,
        statusCode: Int?,
        parseStatus: ScrapeParseStatus,
        parseWarningCount: Int = 0
    ) -> SpringScrapeSample {
        SpringScrapeSample(
            localTimestamp: timestamp,
            monotonicElapsedTime: monotonicElapsedTime,
            testRunID: context.runID,
            stepID: context.stepID,
            targetRPS: context.targetRPS,
            phase: phase,
            scrapeDuration: duration,
            httpStatus: statusCode,
            parseStatus: parseStatus,
            parseWarningCount: parseWarningCount,
            metricValues: nil,
            rawPrometheusScrape: nil
        )
    }

    private func sleepRemainder(_ interval: Double, cycleStarted: Double) async {
        let elapsed = ProcessInfo.processInfo.systemUptime - cycleStarted
        let remainder = max(0, interval - elapsed)
        guard remainder > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(remainder * 1_000_000_000))
    }
}
