import Foundation

public struct TimeSeriesAligner: Sendable {
    public init() {}

    public func align(
        springSamples: [SpringScrapeSample],
        k6Points: [K6TimeSeriesPoint],
        primaryHikariPool: String? = nil,
        primaryServerURI: String? = nil
    ) -> [IntegratedTimeSeriesPoint] {
        let ordered = springSamples.sorted { $0.monotonicElapsedTime < $1.monotonicElapsedTime }
        var previous: SpringScrapeSample?
        return ordered.compactMap { sample in
            guard let metric = sample.metricValues else { return nil }
            let nearest = sample.phase == .load
                ? nearestK6Point(to: sample.localTimestamp, points: k6Points)
                : nil
            let hikari = selectedPool(metric.hikariPools, named: primaryHikariPool)
            let previousMetric = previous?.metricValues
            let previousHikari = previousMetric.flatMap { selectedPool($0.hikariPools, named: primaryHikariPool) }
            let elapsed = previous.map { sample.monotonicElapsedTime - $0.monotonicElapsedTime }

            let gcPause = intervalDelta(current: metric.gcPauseTotalSeconds, previous: previousMetric?.gcPauseTotalSeconds)
                .map { $0 * 1_000 }
            let acquireMilliseconds: Double?
            if let count = intervalDelta(current: hikari?.acquireCount, previous: previousHikari?.acquireCount),
               let total = intervalDelta(current: hikari?.acquireTotalSeconds, previous: previousHikari?.acquireTotalSeconds),
               count > 0 {
                acquireMilliseconds = total / count * 1_000
            } else {
                acquireMilliseconds = nil
            }
            let serverRequestRate: Double?
            let currentHTTP = selectedHTTP(metric, uri: primaryServerURI)
            let previousHTTP = previousMetric.map { previousSnapshot in
                selectedHTTP(previousSnapshot, uri: primaryServerURI)
            }
            if let count = intervalDelta(current: currentHTTP.requestCount, previous: previousHTTP?.requestCount),
               let elapsed, elapsed > 0 {
                serverRequestRate = count / elapsed
            } else {
                serverRequestRate = nil
            }
            let utilization: Double?
            if let active = hikari?.active, let maximum = hikari?.maximum, maximum > 0 {
                utilization = active / maximum * 100
            } else {
                utilization = nil
            }
            previous = sample
            return IntegratedTimeSeriesPoint(
                timestamp: sample.localTimestamp,
                elapsedSeconds: sample.monotonicElapsedTime,
                phase: sample.phase,
                actualRPS: nearest?.actualRPS,
                p95Milliseconds: nearest?.p95Milliseconds,
                p99Milliseconds: nearest?.p99Milliseconds,
                processCPUPercent: metric.processCPUPercent,
                heapUsagePercent: metric.heapUsagePercent,
                gcPauseMilliseconds: gcPause,
                hikariActive: hikari?.active,
                hikariIdle: hikari?.idle,
                hikariMaximum: hikari?.maximum,
                hikariPending: hikari?.pending,
                hikariUtilizationPercent: utilization,
                hikariAcquireMilliseconds: acquireMilliseconds,
                tomcatBusy: metric.tomcatBusyThreads,
                tomcatMaximum: metric.tomcatMaxThreads,
                serverRequestRate: serverRequestRate
            )
        }
    }

    private func nearestK6Point(to timestamp: Date, points: [K6TimeSeriesPoint]) -> K6TimeSeriesPoint? {
        guard let nearest = points.min(by: {
            abs($0.timestamp.timeIntervalSince(timestamp)) < abs($1.timestamp.timeIntervalSince(timestamp))
        }), abs(nearest.timestamp.timeIntervalSince(timestamp)) <= 1.5 else { return nil }
        return nearest
    }

    private func selectedPool(
        _ pools: [String: HikariPoolSnapshot],
        named name: String?
    ) -> HikariPoolSnapshot? {
        if let name { return pools[name] }
        if pools.count == 1 { return pools.values.first }
        guard !pools.isEmpty else { return nil }
        let values = Array(pools.values)
        var aggregate = HikariPoolSnapshot()
        aggregate.active = optionalSum(values.map(\.active))
        aggregate.idle = optionalSum(values.map(\.idle))
        aggregate.maximum = optionalSum(values.map(\.maximum))
        aggregate.pending = optionalSum(values.map(\.pending))
        aggregate.acquireCount = optionalSum(values.map(\.acquireCount))
        aggregate.acquireTotalSeconds = optionalSum(values.map(\.acquireTotalSeconds))
        return aggregate
    }

    private func selectedHTTP(_ snapshot: SpringMetricSnapshot, uri: String?) -> HTTPServerSnapshot {
        guard let uri else { return snapshot.httpServer }
        return snapshot.httpServerByURI[uri] ?? HTTPServerSnapshot()
    }

    private func optionalSum(_ values: [Double?]) -> Double? {
        let present = values.compactMap { $0 }
        return present.isEmpty ? nil : present.reduce(0, +)
    }

    private func intervalDelta(current: Double?, previous: Double?) -> Double? {
        guard let current, let previous, current >= previous else { return nil }
        return current - previous
    }
}
