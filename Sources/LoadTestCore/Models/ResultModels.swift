import Foundation

public struct GaugeStatistics: Codable, Sendable, Equatable {
    public let average: Double
    public let minimum: Double
    public let maximum: Double

    public init(average: Double, minimum: Double, maximum: Double) {
        self.average = average
        self.minimum = minimum
        self.maximum = maximum
    }
}

public struct HikariPoolSummary: Codable, Sendable, Equatable {
    public var activeAverage: Double?
    public var activeMaximum: Double?
    public var maximumConnections: Double?
    public var minimumConnections: Double?
    public var idleMinimum: Double?
    public var pendingAverage: Double?
    public var pendingMaximum: Double?
    public var pendingConsecutiveSamples: Int
    public var utilizationAveragePercent: Double?
    public var utilizationMaximumPercent: Double?
    public var timeoutDelta: Double?
    public var acquireCountDelta: Double?
    public var acquireAverageMilliseconds: Double?
    public var acquireMaximumMilliseconds: Double?
    public var usageCountDelta: Double?
    public var usageAverageMilliseconds: Double?
    public var usageMaximumMilliseconds: Double?
    public var creationCountDelta: Double?
    public var creationAverageMilliseconds: Double?
    public var creationMaximumMilliseconds: Double?
    public var counterResetDetected: Bool

    public init() {
        pendingConsecutiveSamples = 0
        counterResetDetected = false
    }
}

public struct SpringStepSummary: Codable, Sendable, Equatable {
    public var springMetricsAvailable: Bool
    public var scrapeCount: Int
    public var scrapeFailureCount: Int
    public var scrapeFailureRatePercent: Double
    public var processCPUAveragePercent: Double?
    public var processCPUMaximumPercent: Double?
    public var systemCPUAveragePercent: Double?
    public var systemCPUMaximumPercent: Double?
    public var availableProcessorCountMaximum: Double?
    public var processUptimeMaximumSeconds: Double?
    public var heapUsedAverageBytes: Double?
    public var heapUsedMaximumBytes: Double?
    public var heapCommittedAverageBytes: Double?
    public var heapCommittedMaximumBytes: Double?
    public var heapMaximumBytes: Double?
    public var nonHeapUsedAverageBytes: Double?
    public var nonHeapUsedMaximumBytes: Double?
    public var heapUsageAveragePercent: Double?
    public var heapUsageMaximumPercent: Double?
    public var gcPauseCountDelta: Double?
    public var gcPauseTotalMilliseconds: Double?
    public var gcPauseMaximumMilliseconds: Double?
    public var gcPauseP95Milliseconds: Double?
    public var gcPauseP99Milliseconds: Double?
    public var gcOverheadPercent: Double?
    public var allocationBytesDelta: Double?
    public var allocationBytesPerSecond: Double?
    public var promotedBytesDelta: Double?
    public var promotedBytesPerSecond: Double?
    public var liveThreadsAverage: Double?
    public var liveThreadsMaximum: Double?
    public var peakThreadsMaximum: Double?
    public var daemonThreadsMaximum: Double?
    public var startedThreadsDelta: Double?
    public var virtualThreadsMaximum: Double?
    public var tomcatCurrentAverage: Double?
    public var tomcatCurrentMaximum: Double?
    public var tomcatBusyAverage: Double?
    public var tomcatBusyMaximum: Double?
    public var tomcatConfiguredMaximum: Double?
    public var tomcatThreadUtilizationMaximumPercent: Double?
    public var hikari: HikariPoolSummary?
    public var hikariTotal: HikariPoolSummary?
    public var hikariPools: [String: HikariPoolSummary]
    public var serverRequestCountDelta: Double?
    public var serverRequestRate: Double?
    public var serverErrorCountDelta: Double?
    public var serverErrorRatePercent: Double?
    public var serverTotalDurationDeltaMilliseconds: Double?
    public var serverAverageDurationMilliseconds: Double?
    public var serverMaximumDurationMilliseconds: Double?
    public var serverP95Milliseconds: Double?
    public var serverP99Milliseconds: Double?
    public var counterResetDetected: Bool
    public var warnings: [String]

    public init() {
        springMetricsAvailable = false
        scrapeCount = 0
        scrapeFailureCount = 0
        scrapeFailureRatePercent = 0
        hikariPools = [:]
        counterResetDetected = false
        warnings = []
    }
}

public struct K6TimeSeriesPoint: Codable, Sendable, Equatable {
    public let timestamp: Date
    public let elapsedSeconds: Double
    public let actualRPS: Double?
    public let p95Milliseconds: Double?
    public let p99Milliseconds: Double?
    public let activeVUs: Double?

    public init(
        timestamp: Date,
        elapsedSeconds: Double,
        actualRPS: Double?,
        p95Milliseconds: Double?,
        p99Milliseconds: Double?,
        activeVUs: Double?
    ) {
        self.timestamp = timestamp
        self.elapsedSeconds = elapsedSeconds
        self.actualRPS = actualRPS
        self.p95Milliseconds = p95Milliseconds
        self.p99Milliseconds = p99Milliseconds
        self.activeVUs = activeVUs
    }
}

public struct K6StepSummary: Codable, Sendable, Equatable {
    public let targetRPS: Int
    public let actualRPS: Double?
    public let p50Milliseconds: Double?
    public let p95Milliseconds: Double?
    public let p99Milliseconds: Double?
    public let errorRatePercent: Double?
    public let activeVUsMaximum: Double?
    public let droppedIterations: Double?
    public let durationSeconds: Double
    public let timeSeries: [K6TimeSeriesPoint]
    public let exitCode: Int32

    public init(
        targetRPS: Int,
        actualRPS: Double?,
        p50Milliseconds: Double?,
        p95Milliseconds: Double?,
        p99Milliseconds: Double?,
        errorRatePercent: Double?,
        activeVUsMaximum: Double?,
        droppedIterations: Double?,
        durationSeconds: Double,
        timeSeries: [K6TimeSeriesPoint],
        exitCode: Int32 = 0
    ) {
        self.targetRPS = targetRPS
        self.actualRPS = actualRPS
        self.p50Milliseconds = p50Milliseconds
        self.p95Milliseconds = p95Milliseconds
        self.p99Milliseconds = p99Milliseconds
        self.errorRatePercent = errorRatePercent
        self.activeVUsMaximum = activeVUsMaximum
        self.droppedIterations = droppedIterations
        self.durationSeconds = durationSeconds
        self.timeSeries = timeSeries
        self.exitCode = exitCode
    }
}

public enum AnalysisSeverity: String, Codable, Sendable {
    case info
    case warning
    case critical
}

public struct AnalysisFinding: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let rule: String
    public let severity: AnalysisSeverity
    public let evidence: [String]
    public let message: String

    public init(id: String, rule: String, severity: AnalysisSeverity, evidence: [String], message: String) {
        self.id = id
        self.rule = rule
        self.severity = severity
        self.evidence = evidence
        self.message = message
    }
}

public struct CombinedStepResult: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let stepIndex: Int
    public let stepID: String
    public let k6: K6StepSummary
    public let spring: SpringStepSummary
    public var findings: [AnalysisFinding]

    public init(
        stepIndex: Int,
        stepID: String,
        k6: K6StepSummary,
        spring: SpringStepSummary,
        findings: [AnalysisFinding] = []
    ) {
        id = stepID
        self.stepIndex = stepIndex
        self.stepID = stepID
        self.k6 = k6
        self.spring = spring
        self.findings = findings
    }
}

public struct IntegratedTimeSeriesPoint: Codable, Sendable, Equatable {
    public let timestamp: Date
    public let elapsedSeconds: Double
    public let phase: MetricsPhase
    public let actualRPS: Double?
    public let p95Milliseconds: Double?
    public let p99Milliseconds: Double?
    public let processCPUPercent: Double?
    public let heapUsagePercent: Double?
    public let gcPauseMilliseconds: Double?
    public let hikariActive: Double?
    public let hikariIdle: Double?
    public let hikariMaximum: Double?
    public let hikariPending: Double?
    public let hikariUtilizationPercent: Double?
    public let hikariAcquireMilliseconds: Double?
    public let tomcatBusy: Double?
    public let tomcatMaximum: Double?
    public let serverRequestRate: Double?

    public init(
        timestamp: Date,
        elapsedSeconds: Double,
        phase: MetricsPhase,
        actualRPS: Double?,
        p95Milliseconds: Double?,
        p99Milliseconds: Double?,
        processCPUPercent: Double?,
        heapUsagePercent: Double?,
        gcPauseMilliseconds: Double?,
        hikariActive: Double?,
        hikariIdle: Double?,
        hikariMaximum: Double?,
        hikariPending: Double?,
        hikariUtilizationPercent: Double?,
        hikariAcquireMilliseconds: Double?,
        tomcatBusy: Double?,
        tomcatMaximum: Double?,
        serverRequestRate: Double?
    ) {
        self.timestamp = timestamp
        self.elapsedSeconds = elapsedSeconds
        self.phase = phase
        self.actualRPS = actualRPS
        self.p95Milliseconds = p95Milliseconds
        self.p99Milliseconds = p99Milliseconds
        self.processCPUPercent = processCPUPercent
        self.heapUsagePercent = heapUsagePercent
        self.gcPauseMilliseconds = gcPauseMilliseconds
        self.hikariActive = hikariActive
        self.hikariIdle = hikariIdle
        self.hikariMaximum = hikariMaximum
        self.hikariPending = hikariPending
        self.hikariUtilizationPercent = hikariUtilizationPercent
        self.hikariAcquireMilliseconds = hikariAcquireMilliseconds
        self.tomcatBusy = tomcatBusy
        self.tomcatMaximum = tomcatMaximum
        self.serverRequestRate = serverRequestRate
    }
}

public struct LoadTestRunResult: Codable, Sendable, Equatable {
    public let runID: String
    public let startedAt: Date
    public let finishedAt: Date
    public let steps: [CombinedStepResult]
    public let integratedTimeSeriesByStep: [String: [IntegratedTimeSeriesPoint]]
    public let metricsNotice: String?

    public init(
        runID: String,
        startedAt: Date,
        finishedAt: Date,
        steps: [CombinedStepResult],
        integratedTimeSeriesByStep: [String: [IntegratedTimeSeriesPoint]] = [:],
        metricsNotice: String?
    ) {
        self.runID = runID
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.steps = steps
        self.integratedTimeSeriesByStep = integratedTimeSeriesByStep
        self.metricsNotice = metricsNotice
    }
}

public struct LoadTestRunRecord: Codable, Sendable, Equatable, Identifiable {
    public let schemaVersion: Int
    public let runID: String
    public let startedAt: Date
    public let finishedAt: Date
    public let targetRPS: [Int]
    public let maxActualRPS: Double?
    public let maxP95Milliseconds: Double?
    public let maxP99Milliseconds: Double?
    public let maxErrorRatePercent: Double?
    public let springMetricsAvailable: Bool
    public let findingCount: Int
    public let criticalFindingCount: Int
    public let requiresReview: Bool

    public var id: String { runID }

    public init(
        runID: String,
        startedAt: Date,
        finishedAt: Date,
        targetRPS: [Int],
        maxActualRPS: Double?,
        maxP95Milliseconds: Double?,
        maxP99Milliseconds: Double?,
        maxErrorRatePercent: Double?,
        springMetricsAvailable: Bool,
        findingCount: Int,
        criticalFindingCount: Int,
        requiresReview: Bool
    ) {
        self.schemaVersion = 1
        self.runID = runID
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.targetRPS = targetRPS
        self.maxActualRPS = maxActualRPS
        self.maxP95Milliseconds = maxP95Milliseconds
        self.maxP99Milliseconds = maxP99Milliseconds
        self.maxErrorRatePercent = maxErrorRatePercent
        self.springMetricsAvailable = springMetricsAvailable
        self.findingCount = findingCount
        self.criticalFindingCount = criticalFindingCount
        self.requiresReview = requiresReview
    }

    public init(result: LoadTestRunResult) {
        let actualRPS = result.steps.compactMap { $0.k6.actualRPS }.finiteValues
        let p95 = result.steps.compactMap { $0.k6.p95Milliseconds }.finiteValues
        let p99 = result.steps.compactMap { $0.k6.p99Milliseconds }.finiteValues
        let errorRate = result.steps.compactMap { $0.k6.errorRatePercent }.finiteValues
        let findings = result.steps.flatMap { $0.findings }
        let k6RequiresReview = result.steps.contains { step in
            step.k6.exitCode != 0
                || (step.k6.errorRatePercent ?? 0) > 0
                || (step.k6.droppedIterations ?? 0) > 0
        }
        let hasSpringWarnings = result.steps.contains {
            !$0.spring.warnings.isEmpty || $0.spring.counterResetDetected
        }

        self.init(
            runID: result.runID,
            startedAt: result.startedAt,
            finishedAt: result.finishedAt,
            targetRPS: result.steps.map { $0.k6.targetRPS },
            maxActualRPS: actualRPS.max(),
            maxP95Milliseconds: p95.max(),
            maxP99Milliseconds: p99.max(),
            maxErrorRatePercent: errorRate.max(),
            springMetricsAvailable: result.steps.contains { $0.spring.springMetricsAvailable },
            findingCount: findings.count,
            criticalFindingCount: findings.count(where: { $0.severity == .critical }),
            requiresReview: k6RequiresReview || hasSpringWarnings || !findings.isEmpty || result.metricsNotice != nil
        )
    }
}

private extension Array where Element == Double {
    var finiteValues: [Double] { filter(\.isFinite) }
}
