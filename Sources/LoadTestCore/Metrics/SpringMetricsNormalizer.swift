import Foundation

public struct SpringMetricsNormalizer: Sendable {
    public init() {}

    public func normalize(
        _ document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> SpringMetricSnapshot {
        var result = SpringMetricSnapshot()

        result.processCPUPercent = percentage(singleValue(.processCPU, in: document, discovery: discovery))
        result.systemCPUPercent = percentage(singleValue(.systemCPU, in: document, discovery: discovery))
        result.processorCount = singleValue(.processorCount, in: document, discovery: discovery)
        result.processUptimeSeconds = singleValue(.processUptime, in: document, discovery: discovery)

        result.heapUsedBytes = memorySum(.heapUsed, area: "heap", in: document, discovery: discovery)
        result.heapCommittedBytes = memorySum(.heapCommitted, area: "heap", in: document, discovery: discovery)
        result.heapMaxBytes = memorySum(.heapMax, area: "heap", requirePositive: true, in: document, discovery: discovery)
        result.nonHeapUsedBytes = memorySum(.heapUsed, area: "nonheap", in: document, discovery: discovery)
        result.heapUsagePercent = heapUsagePercent(in: document, discovery: discovery)

        result.gcPauseCount = sum(.gcPauseCount, in: document, discovery: discovery)
        result.gcPauseTotalSeconds = sum(.gcPauseSum, in: document, discovery: discovery)
        result.gcPauseMaxSeconds = maximum(.gcPauseMax, in: document, discovery: discovery)
        result.gcPauseBuckets = histogramBuckets(
            named: bucketName(for: discovery.metricName(for: .gcPauseCount)),
            in: document
        )
        result.allocatedBytesTotal = sum(.allocated, in: document, discovery: discovery)
        result.promotedBytesTotal = sum(.promoted, in: document, discovery: discovery)

        result.liveThreads = sum(.liveThreads, in: document, discovery: discovery)
        result.peakThreads = sum(.peakThreads, in: document, discovery: discovery)
        result.daemonThreads = sum(.daemonThreads, in: document, discovery: discovery)
        result.startedThreadsTotal = sum(.startedThreads, in: document, discovery: discovery)
        result.virtualThreads = sum(.virtualThreads, in: document, discovery: discovery)

        result.tomcatCurrentThreads = sum(.tomcatCurrent, in: document, discovery: discovery)
        result.tomcatBusyThreads = sum(.tomcatBusy, in: document, discovery: discovery)
        result.tomcatMaxThreads = sum(.tomcatMax, in: document, discovery: discovery)

        result.hikariPools = normalizeHikariPools(document, discovery: discovery)
        result.httpServer = normalizeHTTP(document, discovery: discovery)
        let httpURIs = Set(document.samples.compactMap { sample -> String? in
            guard sample.name.hasPrefix("http_server_requests_") else { return nil }
            return sample.labels["uri"]
        })
        for uri in httpURIs.sorted() {
            result.httpServerByURI[uri] = normalizeHTTP(document, discovery: discovery, uri: uri)
        }
        return result
    }

    private func singleValue(
        _ logicalMetric: LogicalMetric,
        in document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> Double? {
        values(logicalMetric, in: document, discovery: discovery).first
    }

    private func sum(
        _ logicalMetric: LogicalMetric,
        in document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> Double? {
        let values = values(logicalMetric, in: document, discovery: discovery)
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    private func maximum(
        _ logicalMetric: LogicalMetric,
        in document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> Double? {
        values(logicalMetric, in: document, discovery: discovery).max()
    }

    private func values(
        _ logicalMetric: LogicalMetric,
        in document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> [Double] {
        guard let name = discovery.metricName(for: logicalMetric) else { return [] }
        return document.samples(named: name).compactMap { finite($0.value) }
    }

    private func memorySum(
        _ logicalMetric: LogicalMetric,
        area: String,
        requirePositive: Bool = false,
        in document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> Double? {
        guard let name = discovery.metricName(for: logicalMetric) else { return nil }
        let values = document.samples(named: name).compactMap { sample -> Double? in
            guard sample.labels["area"] == area, let value = finite(sample.value) else { return nil }
            return !requirePositive || value >= 0 ? value : nil
        }
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    private func heapUsagePercent(
        in document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> Double? {
        guard let usedName = discovery.metricName(for: .heapUsed),
              let maximumName = discovery.metricName(for: .heapMax) else { return nil }
        let maxima = document.samples(named: maximumName).filter { $0.labels["area"] == "heap" }
        var maximumByPool: [String: Double] = [:]
        for sample in maxima {
            guard let value = finite(sample.value), value >= 0 else { continue }
            maximumByPool[memoryPoolKey(sample)] = value
        }
        guard !maximumByPool.isEmpty else { return nil }
        let usedByPool = document.samples(named: usedName).filter { $0.labels["area"] == "heap" }
        var validUsed = 0.0
        var validMaximum = 0.0
        for (pool, maximum) in maximumByPool where maximum > 0 {
            let used = usedByPool
                .filter { memoryPoolKey($0) == pool }
                .compactMap { finite($0.value) }
                .reduce(0, +)
            validUsed += used
            validMaximum += maximum
        }
        return validMaximum > 0 ? validUsed / validMaximum * 100 : nil
    }

    private func memoryPoolKey(_ sample: PrometheusSample) -> String {
        sample.labels["id"] ?? sample.labels["pool"] ?? "default"
    }

    private func normalizeHikariPools(
        _ document: PrometheusDocument,
        discovery: SpringMetricDiscovery
    ) -> [String: HikariPoolSnapshot] {
        var result: [String: HikariPoolSnapshot] = [:]
        let assignments: [(LogicalMetric, WritableKeyPath<HikariPoolSnapshot, Double?>, Bool)] = [
            (.hikariActive, \HikariPoolSnapshot.active, false),
            (.hikariIdle, \HikariPoolSnapshot.idle, false),
            (.hikariMax, \HikariPoolSnapshot.maximum, false),
            (.hikariMin, \HikariPoolSnapshot.minimum, false),
            (.hikariPending, \HikariPoolSnapshot.pending, false),
            (.hikariTimeout, \HikariPoolSnapshot.timeoutTotal, true),
            (.hikariAcquireCount, \HikariPoolSnapshot.acquireCount, true),
            (.hikariAcquireSum, \HikariPoolSnapshot.acquireTotalSeconds, true),
            (.hikariAcquireMax, \HikariPoolSnapshot.acquireMaxSeconds, false),
            (.hikariUsageCount, \HikariPoolSnapshot.usageCount, true),
            (.hikariUsageSum, \HikariPoolSnapshot.usageTotalSeconds, true),
            (.hikariUsageMax, \HikariPoolSnapshot.usageMaxSeconds, false),
            (.hikariCreationCount, \HikariPoolSnapshot.creationCount, true),
            (.hikariCreationSum, \HikariPoolSnapshot.creationTotalSeconds, true),
            (.hikariCreationMax, \HikariPoolSnapshot.creationMaxSeconds, false)
        ]

        for (logicalMetric, keyPath, aggregateBySum) in assignments {
            guard let name = discovery.metricName(for: logicalMetric) else { continue }
            let grouped = Dictionary(grouping: document.samples(named: name)) {
                $0.labels["pool"] ?? "default"
            }
            for (pool, samples) in grouped {
                let values = samples.compactMap { finite($0.value) }
                guard !values.isEmpty else { continue }
                var snapshot = result[pool] ?? HikariPoolSnapshot()
                snapshot[keyPath: keyPath] = aggregateBySum ? values.reduce(0, +) : values.max()
                result[pool] = snapshot
            }
        }
        return result
    }

    private func normalizeHTTP(
        _ document: PrometheusDocument,
        discovery: SpringMetricDiscovery,
        uri: String? = nil
    ) -> HTTPServerSnapshot {
        func matching(_ name: String) -> [PrometheusSample] {
            document.samples(named: name).filter { uri == nil || $0.labels["uri"] == uri }
        }
        let counts = discovery.metricName(for: .serverRequestCount).map(matching) ?? []
        let sums = discovery.metricName(for: .serverRequestSum).map(matching) ?? []
        let maximums = discovery.metricName(for: .serverRequestMax).map(matching) ?? []
        let errors = counts.filter(isServerError)
        return HTTPServerSnapshot(
            requestCount: finiteSum(counts),
            errorCount: finiteSum(errors),
            totalDurationSeconds: finiteSum(sums),
            maximumDurationSeconds: maximums.compactMap { finite($0.value) }.max(),
            buckets: histogramBuckets(
                named: bucketName(for: discovery.metricName(for: .serverRequestCount)),
                in: document,
                uri: uri
            )
        )
    }

    private func isServerError(_ sample: PrometheusSample) -> Bool {
        if sample.labels["outcome"] == "SERVER_ERROR" { return true }
        guard let status = sample.labels["status"], let code = Int(status) else { return false }
        return code >= 500
    }

    private func histogramBuckets(
        named name: String?,
        in document: PrometheusDocument,
        uri: String? = nil
    ) -> [HistogramBucket] {
        guard let name else { return [] }
        let matching = document.samples(named: name).filter { uri == nil || $0.labels["uri"] == uri }
        let grouped = Dictionary(grouping: matching) { $0.labels["le"] ?? "" }
        return grouped.compactMap { upperBound, samples -> HistogramBucket? in
            let bound: Double
            if upperBound == "+Inf" || upperBound == "Inf" {
                bound = .infinity
            } else if let parsed = Double(upperBound) {
                bound = parsed
            } else {
                return nil
            }
            guard let count = finiteSum(samples) else { return nil }
            return HistogramBucket(upperBound: bound, cumulativeCount: count)
        }.sorted { $0.upperBound < $1.upperBound }
    }

    private func finiteSum(_ samples: [PrometheusSample]) -> Double? {
        let values = samples.compactMap { finite($0.value) }
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    private func finite(_ value: Double) -> Double? {
        value.isFinite ? value : nil
    }

    private func percentage(_ value: Double?) -> Double? {
        guard let value, value >= 0 else { return nil }
        return (0...1).contains(value) ? value * 100 : value
    }

    private func bucketName(for countName: String?) -> String? {
        guard let countName, countName.hasSuffix("_count") else { return nil }
        return String(countName.dropLast("_count".count)) + "_bucket"
    }
}
