import Foundation

public enum MetricsPhase: String, Codable, Sendable, CaseIterable {
    case baseline
    case load
    case cooldown
}

public enum ScrapeParseStatus: String, Codable, Sendable {
    case success
    case partial
    case httpError
    case transportError
}

public struct HTTPHeader: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String
    public var isSecret: Bool

    public init(id: UUID = UUID(), name: String = "", value: String = "", isSecret: Bool = true) {
        self.id = id
        self.name = name
        self.value = value
        self.isSecret = isSecret
    }

    public var reportValue: String { isSecret ? "<redacted>" : value }
}

public struct SpringMetricsConfiguration: Sendable {
    public var enabled: Bool
    public var endpointURL: URL
    public var scrapeIntervalSeconds: Double
    public var connectionTimeoutSeconds: Double
    public var requestTimeoutSeconds: Double
    public var required: Bool
    public var saveRawScrapes: Bool
    public var headers: [HTTPHeader]
    public var primaryHikariPool: String?
    public var primaryServerURI: String?

    public init(
        enabled: Bool = true,
        endpointURL: URL = URL(string: "http://127.0.0.1:9292/actuator/prometheus")!,
        scrapeIntervalSeconds: Double = 2,
        connectionTimeoutSeconds: Double = 3,
        requestTimeoutSeconds: Double = 10,
        required: Bool = false,
        saveRawScrapes: Bool = false,
        headers: [HTTPHeader] = [],
        primaryHikariPool: String? = nil,
        primaryServerURI: String? = nil
    ) {
        self.enabled = enabled
        self.endpointURL = endpointURL
        self.scrapeIntervalSeconds = scrapeIntervalSeconds
        self.connectionTimeoutSeconds = connectionTimeoutSeconds
        self.requestTimeoutSeconds = requestTimeoutSeconds
        self.required = required
        self.saveRawScrapes = saveRawScrapes
        self.headers = headers
        self.primaryHikariPool = primaryHikariPool
        self.primaryServerURI = primaryServerURI
    }
}

public struct AnalysisThresholds: Codable, Sendable {
    public var processCPUAveragePercent: Double
    public var processCPUMaxPercent: Double
    public var latencyIncreasePercent: Double
    public var hikariUtilizationPercent: Double
    public var hikariPendingConsecutiveSamples: Int
    public var acquireAverageMilliseconds: Double
    public var acquireIncreaseMultiplier: Double
    public var gcOverheadPercent: Double
    public var heapUsagePercent: Double
    public var tomcatUtilizationPercent: Double
    public var scrapeFailureRatePercent: Double

    public init(
        processCPUAveragePercent: Double = 75,
        processCPUMaxPercent: Double = 85,
        latencyIncreasePercent: Double = 30,
        hikariUtilizationPercent: Double = 90,
        hikariPendingConsecutiveSamples: Int = 2,
        acquireAverageMilliseconds: Double = 100,
        acquireIncreaseMultiplier: Double = 2,
        gcOverheadPercent: Double = 5,
        heapUsagePercent: Double = 80,
        tomcatUtilizationPercent: Double = 90,
        scrapeFailureRatePercent: Double = 20
    ) {
        self.processCPUAveragePercent = processCPUAveragePercent
        self.processCPUMaxPercent = processCPUMaxPercent
        self.latencyIncreasePercent = latencyIncreasePercent
        self.hikariUtilizationPercent = hikariUtilizationPercent
        self.hikariPendingConsecutiveSamples = hikariPendingConsecutiveSamples
        self.acquireAverageMilliseconds = acquireAverageMilliseconds
        self.acquireIncreaseMultiplier = acquireIncreaseMultiplier
        self.gcOverheadPercent = gcOverheadPercent
        self.heapUsagePercent = heapUsagePercent
        self.tomcatUtilizationPercent = tomcatUtilizationPercent
        self.scrapeFailureRatePercent = scrapeFailureRatePercent
    }
}

public struct LoadTestConfiguration: Sendable {
    public var k6ExecutableURL: URL
    public var scriptURL: URL
    public var resultRootURL: URL
    public var targetRPS: [Int]
    public var loadDurationSeconds: Double
    public var baselineDurationSeconds: Double
    public var cooldownDurationSeconds: Double
    public var additionalEnvironment: [String: String]
    public var springMetrics: SpringMetricsConfiguration
    public var thresholds: AnalysisThresholds

    public init(
        k6ExecutableURL: URL = URL(fileURLWithPath: "/usr/local/bin/k6"),
        scriptURL: URL,
        resultRootURL: URL,
        targetRPS: [Int],
        loadDurationSeconds: Double,
        baselineDurationSeconds: Double = 10,
        cooldownDurationSeconds: Double,
        additionalEnvironment: [String: String] = [:],
        springMetrics: SpringMetricsConfiguration = .init(),
        thresholds: AnalysisThresholds = .init()
    ) {
        self.k6ExecutableURL = k6ExecutableURL
        self.scriptURL = scriptURL
        self.resultRootURL = resultRootURL
        self.targetRPS = targetRPS
        self.loadDurationSeconds = loadDurationSeconds
        self.baselineDurationSeconds = baselineDurationSeconds
        self.cooldownDurationSeconds = cooldownDurationSeconds
        self.additionalEnvironment = additionalEnvironment
        self.springMetrics = springMetrics
        self.thresholds = thresholds
    }
}

public enum LogicalMetric: String, Codable, Sendable, CaseIterable {
    case processCPU = "Application CPU"
    case systemCPU = "System CPU"
    case processorCount = "Available Processor Count"
    case processUptime = "Process Uptime"
    case heapUsed = "Heap Used"
    case heapCommitted = "Heap Committed"
    case heapMax = "Heap Max"
    case gcPauseCount = "GC Pause Count"
    case gcPauseSum = "GC Pause Total"
    case gcPauseMax = "GC Pause Maximum"
    case allocated = "Allocation Total"
    case promoted = "Promoted Total"
    case liveThreads = "Live Threads"
    case peakThreads = "Peak Threads"
    case daemonThreads = "Daemon Threads"
    case startedThreads = "Started Threads"
    case virtualThreads = "Virtual Threads"
    case tomcatCurrent = "Tomcat Current Threads"
    case tomcatBusy = "Tomcat Busy Threads"
    case tomcatMax = "Tomcat Max Threads"
    case hikariActive = "Hikari Active"
    case hikariIdle = "Hikari Idle"
    case hikariMax = "Hikari Maximum"
    case hikariMin = "Hikari Minimum"
    case hikariPending = "Hikari Pending"
    case hikariTimeout = "Hikari Timeout"
    case hikariAcquireCount = "Hikari Acquire Count"
    case hikariAcquireSum = "Hikari Acquire Total"
    case hikariAcquireMax = "Hikari Acquire Maximum"
    case hikariUsageCount = "Hikari Usage Count"
    case hikariUsageSum = "Hikari Usage Total"
    case hikariUsageMax = "Hikari Usage Maximum"
    case hikariCreationCount = "Hikari Creation Count"
    case hikariCreationSum = "Hikari Creation Total"
    case hikariCreationMax = "Hikari Creation Maximum"
    case serverRequestCount = "Server Request Count"
    case serverRequestSum = "Server Request Total Duration"
    case serverRequestMax = "Server Request Maximum Duration"
}

public struct SpringMetricDiscovery: Codable, Sendable, Equatable {
    public let availableMetricNames: [String]
    public let mappings: [String: String]
    public let hikariPools: [String]
    public let serverURIs: [String]

    public init(
        availableMetricNames: [String],
        mappings: [String: String],
        hikariPools: [String],
        serverURIs: [String]
    ) {
        self.availableMetricNames = availableMetricNames
        self.mappings = mappings
        self.hikariPools = hikariPools
        self.serverURIs = serverURIs
    }

    public func metricName(for logicalMetric: LogicalMetric) -> String? {
        mappings[logicalMetric.rawValue]
    }
}

public struct HistogramBucket: Codable, Sendable, Equatable {
    public let upperBound: Double
    public let cumulativeCount: Double

    public init(upperBound: Double, cumulativeCount: Double) {
        self.upperBound = upperBound
        self.cumulativeCount = cumulativeCount
    }
}

public struct HikariPoolSnapshot: Codable, Sendable, Equatable {
    public var active: Double?
    public var idle: Double?
    public var maximum: Double?
    public var minimum: Double?
    public var pending: Double?
    public var timeoutTotal: Double?
    public var acquireCount: Double?
    public var acquireTotalSeconds: Double?
    public var acquireMaxSeconds: Double?
    public var usageCount: Double?
    public var usageTotalSeconds: Double?
    public var usageMaxSeconds: Double?
    public var creationCount: Double?
    public var creationTotalSeconds: Double?
    public var creationMaxSeconds: Double?

    public init() {}
}

public struct HTTPServerSnapshot: Codable, Sendable, Equatable {
    public var requestCount: Double?
    public var errorCount: Double?
    public var totalDurationSeconds: Double?
    public var maximumDurationSeconds: Double?
    public var buckets: [HistogramBucket]

    public init(
        requestCount: Double? = nil,
        errorCount: Double? = nil,
        totalDurationSeconds: Double? = nil,
        maximumDurationSeconds: Double? = nil,
        buckets: [HistogramBucket] = []
    ) {
        self.requestCount = requestCount
        self.errorCount = errorCount
        self.totalDurationSeconds = totalDurationSeconds
        self.maximumDurationSeconds = maximumDurationSeconds
        self.buckets = buckets
    }
}

public struct SpringMetricSnapshot: Codable, Sendable, Equatable {
    public var processCPUPercent: Double?
    public var systemCPUPercent: Double?
    public var processorCount: Double?
    public var processUptimeSeconds: Double?
    public var heapUsedBytes: Double?
    public var heapCommittedBytes: Double?
    public var heapMaxBytes: Double?
    public var nonHeapUsedBytes: Double?
    public var heapUsagePercent: Double?
    public var gcPauseCount: Double?
    public var gcPauseTotalSeconds: Double?
    public var gcPauseMaxSeconds: Double?
    public var gcPauseBuckets: [HistogramBucket]
    public var allocatedBytesTotal: Double?
    public var promotedBytesTotal: Double?
    public var liveThreads: Double?
    public var peakThreads: Double?
    public var daemonThreads: Double?
    public var startedThreadsTotal: Double?
    public var virtualThreads: Double?
    public var tomcatCurrentThreads: Double?
    public var tomcatBusyThreads: Double?
    public var tomcatMaxThreads: Double?
    public var hikariPools: [String: HikariPoolSnapshot]
    public var httpServer: HTTPServerSnapshot
    public var httpServerByURI: [String: HTTPServerSnapshot]

    public init() {
        gcPauseBuckets = []
        hikariPools = [:]
        httpServer = .init()
        httpServerByURI = [:]
    }
}

public struct SpringScrapeSample: Codable, Sendable, Equatable {
    public let localTimestamp: Date
    public let monotonicElapsedTime: Double
    public let testRunID: String
    public let stepID: String
    public let targetRPS: Int
    public let phase: MetricsPhase
    public let scrapeDuration: Double
    public let httpStatus: Int?
    public let parseStatus: ScrapeParseStatus
    public let parseWarningCount: Int
    public let metricValues: SpringMetricSnapshot?
    public let rawPrometheusScrape: String?

    public init(
        localTimestamp: Date,
        monotonicElapsedTime: Double,
        testRunID: String,
        stepID: String,
        targetRPS: Int,
        phase: MetricsPhase,
        scrapeDuration: Double,
        httpStatus: Int?,
        parseStatus: ScrapeParseStatus,
        parseWarningCount: Int,
        metricValues: SpringMetricSnapshot?,
        rawPrometheusScrape: String?
    ) {
        self.localTimestamp = localTimestamp
        self.monotonicElapsedTime = monotonicElapsedTime
        self.testRunID = testRunID
        self.stepID = stepID
        self.targetRPS = targetRPS
        self.phase = phase
        self.scrapeDuration = scrapeDuration
        self.httpStatus = httpStatus
        self.parseStatus = parseStatus
        self.parseWarningCount = parseWarningCount
        self.metricValues = metricValues
        self.rawPrometheusScrape = rawPrometheusScrape
    }
}

public struct SpringScrapeError: Codable, Sendable, Equatable {
    public let timestamp: Date
    public let phase: MetricsPhase
    public let message: String

    public init(timestamp: Date, phase: MetricsPhase, message: String) {
        self.timestamp = timestamp
        self.phase = phase
        self.message = message
    }
}

public struct MetricTestConnectionResult: Sendable {
    public let discovery: SpringMetricDiscovery
    public let warnings: [String]

    public init(discovery: SpringMetricDiscovery, warnings: [String]) {
        self.discovery = discovery
        self.warnings = warnings
    }
}

public enum LoadTestCoreError: LocalizedError {
    case invalidConfiguration(String)
    case metricsValidationFailed(String)
    case k6Failed(exitCode: Int32)
    case reportGenerationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message), .metricsValidationFailed(let message), .reportGenerationFailed(let message):
            return message
        case .k6Failed(let exitCode):
            return "k6가 종료 코드 \(exitCode)로 실패했습니다."
        }
    }
}
