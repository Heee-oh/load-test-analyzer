import Foundation

public struct SpringMetricDiscoveryService: Sendable {
    public static let candidates: [LogicalMetric: [String]] = [
        .processCPU: ["process_cpu_usage"],
        .systemCPU: ["system_cpu_usage"],
        .processorCount: ["system_cpu_count"],
        .processUptime: ["process_uptime_seconds"],
        .heapUsed: ["jvm_memory_used_bytes"],
        .heapCommitted: ["jvm_memory_committed_bytes"],
        .heapMax: ["jvm_memory_max_bytes"],
        .gcPauseCount: ["jvm_gc_pause_seconds_count"],
        .gcPauseSum: ["jvm_gc_pause_seconds_sum"],
        .gcPauseMax: ["jvm_gc_pause_seconds_max"],
        .allocated: ["jvm_gc_memory_allocated_bytes_total"],
        .promoted: ["jvm_gc_memory_promoted_bytes_total"],
        .liveThreads: ["jvm_threads_live_threads"],
        .peakThreads: ["jvm_threads_peak_threads"],
        .daemonThreads: ["jvm_threads_daemon_threads"],
        .startedThreads: ["jvm_threads_started_threads_total"],
        .virtualThreads: ["jvm_threads_virtual_threads", "jvm_threads_virtual_live_threads"],
        .tomcatCurrent: ["tomcat_threads_current_threads"],
        .tomcatBusy: ["tomcat_threads_busy_threads"],
        .tomcatMax: ["tomcat_threads_config_max_threads"],
        .hikariActive: ["hikaricp_connections_active"],
        .hikariIdle: ["hikaricp_connections_idle"],
        .hikariMax: ["hikaricp_connections_max"],
        .hikariMin: ["hikaricp_connections_min"],
        .hikariPending: ["hikaricp_connections_pending"],
        .hikariTimeout: ["hikaricp_connections_timeout_total"],
        .hikariAcquireCount: ["hikaricp_connections_acquire_seconds_count"],
        .hikariAcquireSum: ["hikaricp_connections_acquire_seconds_sum"],
        .hikariAcquireMax: ["hikaricp_connections_acquire_seconds_max"],
        .hikariUsageCount: ["hikaricp_connections_usage_seconds_count"],
        .hikariUsageSum: ["hikaricp_connections_usage_seconds_sum"],
        .hikariUsageMax: ["hikaricp_connections_usage_seconds_max"],
        .hikariCreationCount: ["hikaricp_connections_creation_seconds_count"],
        .hikariCreationSum: ["hikaricp_connections_creation_seconds_sum"],
        .hikariCreationMax: ["hikaricp_connections_creation_seconds_max"],
        .serverRequestCount: ["http_server_requests_seconds_count"],
        .serverRequestSum: ["http_server_requests_seconds_sum"],
        .serverRequestMax: ["http_server_requests_seconds_max"]
    ]

    public init() {}

    public func discover(in document: PrometheusDocument) -> SpringMetricDiscovery {
        let names = Set(document.metricNames)
        var mappings: [String: String] = [:]
        for logicalMetric in LogicalMetric.allCases {
            if let match = Self.candidates[logicalMetric]?.first(where: names.contains) {
                mappings[logicalMetric.rawValue] = match
            }
        }

        let pools = Set(document.samples.compactMap { sample -> String? in
            guard sample.name.hasPrefix("hikaricp_") else { return nil }
            return sample.labels["pool"] ?? "default"
        })
        let uris = Set(document.samples.compactMap { sample -> String? in
            guard sample.name.hasPrefix("http_server_requests_") else { return nil }
            return sample.labels["uri"]
        })

        return SpringMetricDiscovery(
            availableMetricNames: document.metricNames,
            mappings: mappings,
            hikariPools: pools.sorted(),
            serverURIs: uris.sorted()
        )
    }
}
