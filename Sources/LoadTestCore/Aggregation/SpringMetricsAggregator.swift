import Foundation

public struct SpringMetricsAggregator: Sendable {
    public init() {}

    public func aggregate(
        samples: [SpringScrapeSample],
        loadDurationSeconds: Double,
        primaryHikariPool: String? = nil,
        primaryServerURI: String? = nil
    ) -> SpringStepSummary {
        let ordered = samples.sorted { $0.monotonicElapsedTime < $1.monotonicElapsedTime }
        let loadSamples = ordered.filter { $0.phase == .load }
        let load = loadSamples.compactMap(\.metricValues)
        var summary = SpringStepSummary()
        summary.scrapeCount = ordered.count
        summary.scrapeFailureCount = ordered.filter {
            $0.metricValues == nil || $0.parseStatus != .success
        }.count
        summary.scrapeFailureRatePercent = ordered.isEmpty
            ? 0
            : Double(summary.scrapeFailureCount) / Double(ordered.count) * 100
        summary.springMetricsAvailable = !load.isEmpty

        guard !load.isEmpty else {
            summary.warnings.append("Spring Boot 메트릭을 수집하지 못했습니다. k6 결과 보고서는 정상 생성되지만 서버 내부 병목 분석은 제한됩니다.")
            return summary
        }
        if !ordered.contains(where: { $0.phase == .baseline && $0.metricValues != nil })
            || !ordered.contains(where: { $0.phase == .cooldown && $0.metricValues != nil }) {
            summary.warnings.append("Counter delta 계산에 필요한 load 직전 baseline 또는 load 직후 cooldown sample이 없어 delta 값은 N/A일 수 있습니다.")
        }

        applyGauge(ordered: load, value: { $0.processCPUPercent }) {
            summary.processCPUAveragePercent = $0.average
            summary.processCPUMaximumPercent = $0.maximum
        }
        applyGauge(ordered: load, value: { $0.systemCPUPercent }) {
            summary.systemCPUAveragePercent = $0.average
            summary.systemCPUMaximumPercent = $0.maximum
        }
        summary.availableProcessorCountMaximum = gaugeStatistics(load, value: { $0.processorCount })?.maximum
        summary.processUptimeMaximumSeconds = gaugeStatistics(load, value: { $0.processUptimeSeconds })?.maximum
        applyGauge(ordered: load, value: { $0.heapUsedBytes }) {
            summary.heapUsedAverageBytes = $0.average
            summary.heapUsedMaximumBytes = $0.maximum
        }
        applyGauge(ordered: load, value: { $0.heapCommittedBytes }) {
            summary.heapCommittedAverageBytes = $0.average
            summary.heapCommittedMaximumBytes = $0.maximum
        }
        summary.heapMaximumBytes = gaugeStatistics(load, value: { $0.heapMaxBytes })?.maximum
        applyGauge(ordered: load, value: { $0.nonHeapUsedBytes }) {
            summary.nonHeapUsedAverageBytes = $0.average
            summary.nonHeapUsedMaximumBytes = $0.maximum
        }
        applyGauge(ordered: load, value: { $0.heapUsagePercent }) {
            summary.heapUsageAveragePercent = $0.average
            summary.heapUsageMaximumPercent = $0.maximum
        }
        applyGauge(ordered: load, value: { $0.liveThreads }) {
            summary.liveThreadsAverage = $0.average
            summary.liveThreadsMaximum = $0.maximum
        }
        summary.peakThreadsMaximum = gaugeStatistics(load, value: { $0.peakThreads })?.maximum
        summary.daemonThreadsMaximum = gaugeStatistics(load, value: { $0.daemonThreads })?.maximum
        summary.virtualThreadsMaximum = gaugeStatistics(load, value: { $0.virtualThreads })?.maximum
        applyGauge(ordered: load, value: { $0.tomcatCurrentThreads }) {
            summary.tomcatCurrentAverage = $0.average
            summary.tomcatCurrentMaximum = $0.maximum
        }
        applyGauge(ordered: load, value: { $0.tomcatBusyThreads }) {
            summary.tomcatBusyAverage = $0.average
            summary.tomcatBusyMaximum = $0.maximum
        }
        summary.tomcatConfiguredMaximum = gaugeStatistics(load, value: { $0.tomcatMaxThreads })?.maximum
        summary.tomcatThreadUtilizationMaximumPercent = gaugeStatistics(load) { snapshot in
            guard let busy = snapshot.tomcatBusyThreads,
                  let maximum = snapshot.tomcatMaxThreads,
                  maximum > 0 else { return nil }
            return busy / maximum * 100
        }?.maximum

        let gcCount = counterDelta(ordered, value: { $0.gcPauseCount })
        applyReset(gcCount.reset, name: "jvm_gc_pause_seconds_count", summary: &summary)
        summary.gcPauseCountDelta = gcCount.value
        let gcTotal = counterDelta(ordered, value: { $0.gcPauseTotalSeconds })
        applyReset(gcTotal.reset, name: "jvm_gc_pause_seconds_sum", summary: &summary)
        if let delta = gcTotal.value {
            summary.gcPauseTotalMilliseconds = delta * 1_000
            summary.gcOverheadPercent = loadDurationSeconds > 0 ? delta / loadDurationSeconds * 100 : nil
        }
        summary.gcPauseMaximumMilliseconds = gaugeStatistics(load, value: { $0.gcPauseMaxSeconds })?.maximum.mapMilliseconds
        let gcHistogram = histogramDelta(ordered, buckets: { $0.gcPauseBuckets })
        applyReset(gcHistogram.reset, name: "jvm_gc_pause_seconds_bucket", summary: &summary)
        summary.gcPauseP95Milliseconds = histogramQuantile(0.95, buckets: gcHistogram.buckets)?.mapMilliseconds
        summary.gcPauseP99Milliseconds = histogramQuantile(0.99, buckets: gcHistogram.buckets)?.mapMilliseconds
        let allocation = counterDelta(ordered, value: { $0.allocatedBytesTotal })
        applyReset(allocation.reset, name: "jvm_gc_memory_allocated_bytes_total", summary: &summary)
        if let delta = allocation.value {
            summary.allocationBytesDelta = delta
            summary.allocationBytesPerSecond = loadDurationSeconds > 0 ? delta / loadDurationSeconds : nil
        }
        let promoted = counterDelta(ordered, value: { $0.promotedBytesTotal })
        applyReset(promoted.reset, name: "jvm_gc_memory_promoted_bytes_total", summary: &summary)
        if let delta = promoted.value {
            summary.promotedBytesDelta = delta
            summary.promotedBytesPerSecond = loadDurationSeconds > 0 ? delta / loadDurationSeconds : nil
        }
        let startedThreads = counterDelta(ordered, value: { $0.startedThreadsTotal })
        applyReset(startedThreads.reset, name: "jvm_threads_started_threads_total", summary: &summary)
        summary.startedThreadsDelta = startedThreads.value

        let pools = Set(load.flatMap { $0.hikariPools.keys })
        for pool in pools.sorted() {
            summary.hikariPools[pool] = summarizeHikari(
                pool: pool,
                ordered: ordered,
                load: load,
                loadSamples: loadSamples
            )
        }
        if !summary.hikariPools.isEmpty {
            summary.hikariTotal = summarizeHikari(
                pool: nil,
                ordered: ordered,
                load: load,
                loadSamples: loadSamples
            )
            if let primaryHikariPool {
                summary.hikari = summary.hikariPools[primaryHikariPool]
            } else {
                summary.hikari = summary.hikariTotal
            }
        }
        if summary.hikariTotal?.counterResetDetected == true
            || summary.hikariPools.values.contains(where: \.counterResetDetected) {
            summary.counterResetDetected = true
            summary.warnings.append("Hikari counter reset이 감지되어 해당 delta 기반 값은 N/A로 처리했습니다.")
        }

        let httpValue: (SpringMetricSnapshot) -> HTTPServerSnapshot = { snapshot in
            if let primaryServerURI {
                return snapshot.httpServerByURI[primaryServerURI] ?? HTTPServerSnapshot()
            }
            return snapshot.httpServer
        }
        let serverRequests = counterDelta(ordered, value: { httpValue($0).requestCount })
        applyReset(serverRequests.reset, name: "http_server_requests_seconds_count", summary: &summary)
        if let delta = serverRequests.value {
            summary.serverRequestCountDelta = delta
            summary.serverRequestRate = loadDurationSeconds > 0 ? delta / loadDurationSeconds : nil
        }
        let serverErrors = counterDelta(ordered, value: { httpValue($0).errorCount })
        applyReset(serverErrors.reset, name: "http_server_requests_errors", summary: &summary)
        summary.serverErrorCountDelta = serverErrors.value
        if let requestCount = summary.serverRequestCountDelta,
           let errorCount = summary.serverErrorCountDelta,
           requestCount > 0 {
            summary.serverErrorRatePercent = errorCount / requestCount * 100
        }
        let durationDelta = counterDelta(ordered, value: { httpValue($0).totalDurationSeconds })
        if durationDelta.reset {
            markReset("http_server_requests_seconds_sum", summary: &summary)
        } else if let duration = durationDelta.value {
            summary.serverTotalDurationDeltaMilliseconds = duration * 1_000
            if let count = summary.serverRequestCountDelta, count > 0 {
                summary.serverAverageDurationMilliseconds = duration / count * 1_000
            }
        }
        summary.serverMaximumDurationMilliseconds = gaugeStatistics(load, value: {
            httpValue($0).maximumDurationSeconds
        })?.maximum.mapMilliseconds
        let httpHistogram = histogramDelta(ordered, buckets: { httpValue($0).buckets })
        applyReset(httpHistogram.reset, name: "http_server_requests_seconds_bucket", summary: &summary)
        summary.serverP95Milliseconds = histogramQuantile(0.95, buckets: httpHistogram.buckets)?.mapMilliseconds
        summary.serverP99Milliseconds = histogramQuantile(0.99, buckets: httpHistogram.buckets)?.mapMilliseconds
        return summary
    }

    public func gaugeStatistics(
        _ snapshots: [SpringMetricSnapshot],
        value: (SpringMetricSnapshot) -> Double?
    ) -> GaugeStatistics? {
        let values = snapshots.compactMap(value).filter(\.isFinite)
        guard let minimum = values.min(), let maximum = values.max() else { return nil }
        return GaugeStatistics(
            average: values.reduce(0, +) / Double(values.count),
            minimum: minimum,
            maximum: maximum
        )
    }

    public func counterDelta(
        _ samples: [SpringScrapeSample],
        value: (SpringMetricSnapshot) -> Double?
    ) -> (value: Double?, reset: Bool) {
        let points = counterWindow(samples, value: value)
        guard points.count >= 2 else { return (nil, false) }
        for pair in zip(points, points.dropFirst()) where pair.1 < pair.0 {
            return (nil, true)
        }
        return (points.last! - points.first!, false)
    }

    public func histogramQuantile(_ quantile: Double, buckets: [HistogramBucket]?) -> Double? {
        guard let buckets, !buckets.isEmpty,
              let total = buckets.last?.cumulativeCount,
              total > 0 else { return nil }
        let rank = quantile * total
        var previousCount = 0.0
        var previousBound = 0.0
        for bucket in buckets {
            guard bucket.cumulativeCount >= rank else {
                previousCount = bucket.cumulativeCount
                if bucket.upperBound.isFinite { previousBound = bucket.upperBound }
                continue
            }
            guard bucket.upperBound.isFinite else { return previousBound }
            let countInBucket = bucket.cumulativeCount - previousCount
            guard countInBucket > 0 else { return bucket.upperBound }
            let position = (rank - previousCount) / countInBucket
            return previousBound + (bucket.upperBound - previousBound) * position
        }
        return nil
    }

    private func summarizeHikari(
        pool: String?,
        ordered: [SpringScrapeSample],
        load: [SpringMetricSnapshot],
        loadSamples: [SpringScrapeSample]
    ) -> HikariPoolSummary {
        func snapshot(_ metric: SpringMetricSnapshot) -> HikariPoolSnapshot? {
            if let pool { return metric.hikariPools[pool] }
            guard !metric.hikariPools.isEmpty else { return nil }
            return aggregatePools(metric.hikariPools.values)
        }
        var result = HikariPoolSummary()
        if let stats = gaugeStatistics(load, value: { snapshot($0)?.active }) {
            result.activeAverage = stats.average
            result.activeMaximum = stats.maximum
        }
        result.maximumConnections = gaugeStatistics(load, value: { snapshot($0)?.maximum })?.maximum
        result.minimumConnections = gaugeStatistics(load, value: { snapshot($0)?.minimum })?.maximum
        result.idleMinimum = gaugeStatistics(load, value: { snapshot($0)?.idle })?.minimum
        if let stats = gaugeStatistics(load, value: { snapshot($0)?.pending }) {
            result.pendingAverage = stats.average
            result.pendingMaximum = stats.maximum
        }
        result.pendingConsecutiveSamples = maximumConsecutive(loadSamples) { sample in
            guard let metric = sample.metricValues else { return false }
            return (snapshot(metric)?.pending ?? 0) > 0
        }
        if let stats = gaugeStatistics(load, value: {
            guard let current = snapshot($0), let active = current.active,
                  let maximum = current.maximum, maximum > 0 else { return nil }
            return active / maximum * 100
        }) {
            result.utilizationAveragePercent = stats.average
            result.utilizationMaximumPercent = stats.maximum
        }

        let timeout = counterDelta(ordered, value: { snapshot($0)?.timeoutTotal })
        result.timeoutDelta = timeout.value
        let acquireCount = counterDelta(ordered, value: { snapshot($0)?.acquireCount })
        let acquireSum = counterDelta(ordered, value: { snapshot($0)?.acquireTotalSeconds })
        result.acquireCountDelta = acquireCount.value
        if let count = acquireCount.value, let sum = acquireSum.value, count > 0 {
            result.acquireAverageMilliseconds = sum / count * 1_000
        }
        result.acquireMaximumMilliseconds = gaugeStatistics(load, value: { snapshot($0)?.acquireMaxSeconds })?.maximum.mapMilliseconds
        let usageCount = counterDelta(ordered, value: { snapshot($0)?.usageCount })
        let usageSum = counterDelta(ordered, value: { snapshot($0)?.usageTotalSeconds })
        result.usageCountDelta = usageCount.value
        if let count = usageCount.value, let sum = usageSum.value, count > 0 {
            result.usageAverageMilliseconds = sum / count * 1_000
        }
        result.usageMaximumMilliseconds = gaugeStatistics(load, value: { snapshot($0)?.usageMaxSeconds })?.maximum.mapMilliseconds
        let creationCount = counterDelta(ordered, value: { snapshot($0)?.creationCount })
        let creationSum = counterDelta(ordered, value: { snapshot($0)?.creationTotalSeconds })
        result.creationCountDelta = creationCount.value
        if let count = creationCount.value, let sum = creationSum.value, count > 0 {
            result.creationAverageMilliseconds = sum / count * 1_000
        }
        result.creationMaximumMilliseconds = gaugeStatistics(load, value: { snapshot($0)?.creationMaxSeconds })?.maximum.mapMilliseconds
        result.counterResetDetected = [timeout.reset, acquireCount.reset, acquireSum.reset,
                                       usageCount.reset, usageSum.reset, creationCount.reset,
                                       creationSum.reset].contains(true)
        return result
    }

    private func aggregatePools(_ pools: Dictionary<String, HikariPoolSnapshot>.Values) -> HikariPoolSnapshot {
        var result = HikariPoolSnapshot()
        let values = Array(pools)
        result.active = optionalSum(values.map(\.active))
        result.idle = optionalSum(values.map(\.idle))
        result.maximum = optionalSum(values.map(\.maximum))
        result.minimum = optionalSum(values.map(\.minimum))
        result.pending = optionalSum(values.map(\.pending))
        result.timeoutTotal = optionalSum(values.map(\.timeoutTotal))
        result.acquireCount = optionalSum(values.map(\.acquireCount))
        result.acquireTotalSeconds = optionalSum(values.map(\.acquireTotalSeconds))
        result.acquireMaxSeconds = values.compactMap(\.acquireMaxSeconds).max()
        result.usageCount = optionalSum(values.map(\.usageCount))
        result.usageTotalSeconds = optionalSum(values.map(\.usageTotalSeconds))
        result.usageMaxSeconds = values.compactMap(\.usageMaxSeconds).max()
        result.creationCount = optionalSum(values.map(\.creationCount))
        result.creationTotalSeconds = optionalSum(values.map(\.creationTotalSeconds))
        result.creationMaxSeconds = values.compactMap(\.creationMaxSeconds).max()
        return result
    }

    private func applyGauge(
        ordered: [SpringMetricSnapshot],
        value: (SpringMetricSnapshot) -> Double?,
        apply: (GaugeStatistics) -> Void
    ) {
        if let statistics = gaugeStatistics(ordered, value: value) { apply(statistics) }
    }

    private func applyReset(_ reset: Bool, name: String, summary: inout SpringStepSummary) {
        if reset { markReset(name, summary: &summary) }
    }

    private func markReset(_ name: String, summary: inout SpringStepSummary) {
        summary.counterResetDetected = true
        summary.warnings.append("\(name) counter reset이 감지되어 해당 구간의 delta는 N/A입니다.")
    }

    private func counterWindow(
        _ samples: [SpringScrapeSample],
        value: (SpringMetricSnapshot) -> Double?
    ) -> [Double] {
        let baseline = samples.last { $0.phase == .baseline && $0.metricValues.flatMap(value) != nil }
        let load = samples.filter { $0.phase == .load && $0.metricValues.flatMap(value) != nil }
        let cooldown = samples.first { $0.phase == .cooldown && $0.metricValues.flatMap(value) != nil }
        guard let baseline, let cooldown else { return [] }
        let selected = [baseline] + load + [cooldown]
        return selected.compactMap { $0.metricValues.flatMap(value) }.filter(\.isFinite)
    }

    private func histogramDelta(
        _ samples: [SpringScrapeSample],
        buckets: (SpringMetricSnapshot) -> [HistogramBucket]
    ) -> (buckets: [HistogramBucket]?, reset: Bool) {
        let baseline = samples.last {
            $0.phase == .baseline && $0.metricValues.map { !buckets($0).isEmpty } == true
        }?.metricValues
        let cooldown = samples.first {
            $0.phase == .cooldown && $0.metricValues.map { !buckets($0).isEmpty } == true
        }?.metricValues
        guard let start = baseline, let end = cooldown else { return (nil, false) }
        let startByBound = Dictionary(uniqueKeysWithValues: buckets(start).map { ($0.upperBound, $0.cumulativeCount) })
        var result: [HistogramBucket] = []
        for bucket in buckets(end) {
            guard let startCount = startByBound[bucket.upperBound] else { return (nil, false) }
            guard bucket.cumulativeCount >= startCount else { return (nil, true) }
            result.append(.init(upperBound: bucket.upperBound, cumulativeCount: bucket.cumulativeCount - startCount))
        }
        return (result.sorted { $0.upperBound < $1.upperBound }, false)
    }

    private func maximumConsecutive<T>(_ values: [T], predicate: (T) -> Bool) -> Int {
        var current = 0
        var maximum = 0
        for value in values {
            current = predicate(value) ? current + 1 : 0
            maximum = max(maximum, current)
        }
        return maximum
    }

    private func optionalSum(_ values: [Double?]) -> Double? {
        let present = values.compactMap { $0 }
        return present.isEmpty ? nil : present.reduce(0, +)
    }
}

private extension Double {
    var mapMilliseconds: Double { self * 1_000 }
}
