import AppKit
import Foundation

public struct ReportGenerator: Sendable {
    public init() {}

    public func writeStepArtifacts(
        collection: MetricsCollectionResult,
        springSummary: SpringStepSummary,
        combined: CombinedStepResult,
        integratedTimeSeries: [IntegratedTimeSeriesPoint],
        stepDirectory: URL
    ) throws {
        let encoder = jsonEncoder(pretty: true)
        try encoder.encode(springSummary).write(
            to: stepDirectory.appendingPathComponent("spring-metrics-summary.json"),
            options: .atomic
        )
        try encoder.encode(combined).write(
            to: stepDirectory.appendingPathComponent("normalized-result.json"),
            options: .atomic
        )
        try encoder.encode(integratedTimeSeries).write(
            to: stepDirectory.appendingPathComponent("integrated-timeseries.json"),
            options: .atomic
        )
        if let discovery = collection.discovery {
            try encoder.encode(discovery).write(
                to: stepDirectory.appendingPathComponent("metric-discovery.json"),
                options: .atomic
            )
        }

        let lineEncoder = jsonEncoder(pretty: false)
        var jsonLines = Data()
        for sample in collection.samples {
            jsonLines.append(try lineEncoder.encode(sample))
            jsonLines.append(0x0A)
        }
        try jsonLines.write(
            to: stepDirectory.appendingPathComponent("spring-metrics.jsonl"),
            options: .atomic
        )

        let errorFormatter = ISO8601DateFormatter()
        errorFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let errorLog = collection.errors.map {
            "\(errorFormatter.string(from: $0.timestamp)) [\($0.phase.rawValue)] \($0.message)"
        }.joined(separator: "\n")
        try Data(errorLog.utf8).write(
            to: stepDirectory.appendingPathComponent("spring-scrape-errors.log"),
            options: .atomic
        )
    }

    public func generateRunReport(
        result: LoadTestRunResult,
        integratedTimeSeries: [String: [IntegratedTimeSeriesPoint]],
        configuration: LoadTestConfiguration,
        runDirectory: URL
    ) throws {
        let fileManager = FileManager.default
        let chartsDirectory = runDirectory.appendingPathComponent("charts", isDirectory: true)
        try fileManager.createDirectory(at: chartsDirectory, withIntermediateDirectories: true)

        let encoder = jsonEncoder(pretty: true)
        try encoder.encode(manifest(configuration: configuration, runID: result.runID)).write(
            to: runDirectory.appendingPathComponent("manifest.json"),
            options: .atomic
        )
        try encoder.encode(result.steps).write(
            to: runDirectory.appendingPathComponent("comparison.json"),
            options: .atomic
        )
        try encoder.encode(result.steps.map {
            SpringComparisonEntry(
                stepID: $0.stepID,
                targetRPS: $0.k6.targetRPS,
                actualRPS: $0.k6.actualRPS,
                spring: $0.spring
            )
        }).write(
            to: runDirectory.appendingPathComponent("spring-comparison.json"),
            options: .atomic
        )
        try encoder.encode(result).write(
            to: runDirectory.appendingPathComponent("run-result.json"),
            options: .atomic
        )
        try encoder.encode(LoadTestRunRecord(result: result)).write(
            to: runDirectory.appendingPathComponent("run-record.json"),
            options: .atomic
        )
        try Data(comparisonCSV(result.steps).utf8).write(
            to: runDirectory.appendingPathComponent("comparison.csv"),
            options: .atomic
        )
        let chartFiles = try renderCharts(
            result: result,
            integratedTimeSeries: integratedTimeSeries,
            directory: chartsDirectory
        )
        try Data(summaryMarkdown(result).utf8).write(
            to: runDirectory.appendingPathComponent("summary.md"),
            options: .atomic
        )
        try Data(reportMarkdown(
            result,
            integratedTimeSeries: integratedTimeSeries,
            configuration: configuration,
            chartFiles: chartFiles
        ).utf8).write(
            to: runDirectory.appendingPathComponent("report.md"),
            options: .atomic
        )
        try Data(reportHTML(result, chartFiles: chartFiles).utf8).write(
            to: runDirectory.appendingPathComponent("report.html"),
            options: .atomic
        )
        try Data("complete\n".utf8).write(
            to: runDirectory.appendingPathComponent(".load-test-report-complete"),
            options: .atomic
        )
    }

    private func comparisonCSV(_ steps: [CombinedStepResult]) -> String {
        let headers = [
            "step_id", "target_rps", "actual_rps", "p50_ms", "p95_ms", "p99_ms", "error_rate_percent",
            "active_vus", "dropped_iterations", "process_cpu_avg_percent", "process_cpu_max_percent",
            "system_cpu_avg_percent", "system_cpu_max_percent", "heap_used_max_bytes",
            "heap_usage_max_percent", "gc_pause_count_delta", "gc_pause_total_ms", "gc_pause_max_ms",
            "gc_overhead_percent", "live_threads_max", "tomcat_busy_max",
            "tomcat_thread_utilization_max_percent", "hikari_active_avg", "hikari_active_max",
            "hikari_max", "hikari_idle_min", "hikari_pending_avg", "hikari_pending_max",
            "hikari_utilization_max_percent", "hikari_timeout_delta", "hikari_acquire_avg_ms",
            "hikari_acquire_max_ms", "hikari_usage_avg_ms", "hikari_usage_max_ms",
            "server_request_rate", "server_error_rate", "server_average_duration_ms",
            "spring_metrics_available", "spring_scrape_failure_count", "result"
        ]
        let rows = steps.map { step -> String in
            let k6 = step.k6
            let spring = step.spring
            let hikari = spring.hikari
            let values = [
                step.stepID, String(k6.targetRPS), csv(k6.actualRPS), csv(k6.p50Milliseconds), csv(k6.p95Milliseconds),
                csv(k6.p99Milliseconds), csv(k6.errorRatePercent), csv(k6.activeVUsMaximum),
                csv(k6.droppedIterations), csv(spring.processCPUAveragePercent),
                csv(spring.processCPUMaximumPercent), csv(spring.systemCPUAveragePercent),
                csv(spring.systemCPUMaximumPercent), csv(spring.heapUsedMaximumBytes),
                csv(spring.heapUsageMaximumPercent), csv(spring.gcPauseCountDelta),
                csv(spring.gcPauseTotalMilliseconds), csv(spring.gcPauseMaximumMilliseconds),
                csv(spring.gcOverheadPercent), csv(spring.liveThreadsMaximum),
                csv(spring.tomcatBusyMaximum), csv(spring.tomcatThreadUtilizationMaximumPercent),
                csv(hikari?.activeAverage), csv(hikari?.activeMaximum), csv(hikari?.maximumConnections),
                csv(hikari?.idleMinimum), csv(hikari?.pendingAverage), csv(hikari?.pendingMaximum),
                csv(hikari?.utilizationMaximumPercent), csv(hikari?.timeoutDelta),
                csv(hikari?.acquireAverageMilliseconds), csv(hikari?.acquireMaximumMilliseconds),
                csv(hikari?.usageAverageMilliseconds), csv(hikari?.usageMaximumMilliseconds),
                csv(spring.serverRequestRate), csv(spring.serverErrorRatePercent),
                csv(spring.serverAverageDurationMilliseconds), String(spring.springMetricsAvailable),
                String(spring.scrapeFailureCount), resultStatus(step)
            ]
            return values.joined(separator: ",")
        }
        return ([headers.joined(separator: ",")] + rows).joined(separator: "\n") + "\n"
    }

    private func summaryMarkdown(_ result: LoadTestRunResult) -> String {
        var lines = ["# Load Test Summary", ""]
        lines += summaryMarkdownBody(result, includeRunMetadata: true)
        return lines.joined(separator: "\n") + "\n"
    }

    private func summaryMarkdownBody(
        _ result: LoadTestRunResult,
        includeRunMetadata: Bool,
        includeAnalysisScope: Bool = true
    ) -> [String] {
        var lines: [String] = []
        if includeRunMetadata {
            lines += [
                "- Run ID: \(markdownEscape(result.runID))",
                "- Started: \(iso8601(result.startedAt))",
                "- Finished: \(iso8601(result.finishedAt))",
                ""
            ]
        }
        if let notice = result.metricsNotice {
            lines += ["> \(markdownEscape(notice))", ""]
        }
        lines += [
            "| Target | Actual | p50 | p95 | p99 | Error | Active VUs | Dropped | App CPU | Heap | GC Pause | Hikari Active/Max | Pending | Acquire | Tomcat Busy | Result |",
            "|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---|"
        ]
        for step in result.steps {
            let k6 = step.k6
            let spring = step.spring
            let hikari = spring.hikari
            lines.append([
                String(k6.targetRPS), display(k6.actualRPS), display(k6.p50Milliseconds, suffix: " ms"),
                display(k6.p95Milliseconds, suffix: " ms"),
                display(k6.p99Milliseconds, suffix: " ms"), display(k6.errorRatePercent, suffix: "%"),
                display(k6.activeVUsMaximum), display(k6.droppedIterations),
                display(spring.processCPUMaximumPercent, suffix: "%"),
                display(spring.heapUsageMaximumPercent, suffix: "%"),
                display(spring.gcPauseTotalMilliseconds, suffix: " ms"),
                "\(display(hikari?.activeMaximum))/\(display(hikari?.maximumConnections))",
                display(hikari?.pendingMaximum), display(hikari?.acquireAverageMilliseconds, suffix: " ms"),
                display(spring.tomcatBusyMaximum), resultStatus(step)
            ].joined(separator: " | ").wrappedAsTableRow)
        }
        if result.steps.contains(where: { !$0.spring.hikariPools.isEmpty }) {
            lines += [
                "", "## Hikari Pool 비교", "",
                "| Step | Pool | Active Avg | Active Max | Configured Min | Configured Max | Pending Max | Utilization Max |",
                "|:---|:---|---:|---:|---:|---:|---:|---:|"
            ]
            for step in result.steps {
                for pool in step.spring.hikariPools.keys.sorted() {
                    guard let summary = step.spring.hikariPools[pool] else { continue }
                    lines.append([
                        markdownEscape(step.stepID), markdownEscape(pool), display(summary.activeAverage),
                        display(summary.activeMaximum), display(summary.minimumConnections),
                        display(summary.maximumConnections),
                        display(summary.pendingMaximum), display(summary.utilizationMaximumPercent, suffix: "%")
                    ].joined(separator: " | ").wrappedAsTableRow)
                }
                if let total = step.spring.hikariTotal {
                    lines.append([
                        markdownEscape(step.stepID), "Total", display(total.activeAverage), display(total.activeMaximum),
                        display(total.minimumConnections), display(total.maximumConnections), display(total.pendingMaximum),
                        display(total.utilizationMaximumPercent, suffix: "%")
                    ].joined(separator: " | ").wrappedAsTableRow)
                }
            }
        }
        lines += ["", "## 자동 분석", ""]
        for step in result.steps {
            lines.append("### \(markdownEscape(step.stepID))")
            lines.append("")
            if !step.spring.warnings.isEmpty {
                lines.append(contentsOf: step.spring.warnings.map { "- 경고: \(markdownEscape($0))" })
            }
            if step.findings.isEmpty {
                lines.append("- 설정된 규칙에서 병목 후보가 감지되지 않았습니다.")
            } else {
                lines.append(contentsOf: step.findings.map { "- \(markdownEscape($0.message))" })
            }
            lines.append("")
        }
        if includeAnalysisScope {
            lines += [
                "## 분석 범위", "",
                "Spring Boot 메트릭은 JVM과 애플리케이션 내부 상태, HTTP 요청 및 Connection Pool 상태를 보여줍니다.", "",
                "MySQL 서버 내부 상태와 개별 SQL 병목은 포함하지 않습니다."
            ]
        }
        return lines
    }

    private func reportMarkdown(
        _ result: LoadTestRunResult,
        integratedTimeSeries: [String: [IntegratedTimeSeriesPoint]],
        configuration: LoadTestConfiguration,
        chartFiles: [String]
    ) -> String {
        let sanitized = manifest(configuration: configuration, runID: result.runID)
        var lines = [
            "# Spring + k6 Load Test Report",
            "",
            "## 실행 정보",
            "",
            "| 항목 | 값 |",
            "|:---|:---|",
            markdownRow("Run ID", result.runID),
            markdownRow("Started", iso8601(result.startedAt)),
            markdownRow("Finished", iso8601(result.finishedAt)),
            markdownRow("Duration", display(result.finishedAt.timeIntervalSince(result.startedAt), suffix: " s")),
            "",
            "## 테스트 설정",
            "",
            "| 항목 | 값 |",
            "|:---|:---|",
            markdownRow("Script", sanitized.scriptPath),
            markdownRow("Target RPS", sanitized.targetRPS.map(String.init).joined(separator: ", ")),
            markdownRow("Baseline", display(sanitized.baselineDurationSeconds, suffix: " s")),
            markdownRow("Load", display(sanitized.loadDurationSeconds, suffix: " s")),
            markdownRow("Cooldown", display(sanitized.cooldownDurationSeconds, suffix: " s")),
            markdownRow("Spring Metrics", sanitized.metricsEnabled ? "enabled" : "disabled"),
            markdownRow("Metrics Endpoint", sanitized.metricsEndpoint),
            markdownRow("Scrape Interval", display(sanitized.scrapeIntervalSeconds, suffix: " s")),
            markdownRow("Metrics Required", sanitized.metricsRequired ? "true" : "false"),
            markdownRow("Raw Scrapes", sanitized.saveRawScrapes ? "enabled" : "disabled"),
            markdownRow("Primary Hikari Pool", sanitized.primaryHikariPool ?? "N/A"),
            markdownRow("Primary Server URI", sanitized.primaryServerURI ?? "N/A"),
            ""
        ]

        lines += [
            "### Custom HTTP Headers",
            "",
            "| Header | Stored Value |",
            "|:---|:---|"
        ]
        if sanitized.headers.isEmpty {
            lines.append(markdownRow("-", "없음"))
        } else {
            for name in sanitized.headers.keys.sorted() {
                lines.append(markdownRow(name, sanitized.headers[name] ?? ""))
            }
        }

        lines += ["", "## Step 비교 및 자동 분석", ""]
        lines += summaryMarkdownBody(
            result,
            includeRunMetadata: false,
            includeAnalysisScope: false
        )

        lines += ["", "## Spring Metrics 상세", ""]
        for step in result.steps {
            let spring = step.spring
            let timeSeriesCount = integratedTimeSeries[step.stepID]?.count ?? 0
            lines += [
                "### \(markdownEscape(step.stepID))",
                "",
                "- 통합 시계열 샘플: \(timeSeriesCount)개",
                "",
                "| Metric | Value |",
                "|:---|---:|"
            ]
            let rows: [(String, String)] = [
                ("Spring Metrics Available", spring.springMetricsAvailable ? "true" : "false"),
                ("Scrape Count", String(spring.scrapeCount)),
                ("Scrape Failure Count", String(spring.scrapeFailureCount)),
                ("Scrape Failure Rate", display(spring.scrapeFailureRatePercent, suffix: "%")),
                ("Process CPU Average", display(spring.processCPUAveragePercent, suffix: "%")),
                ("Process CPU Maximum", display(spring.processCPUMaximumPercent, suffix: "%")),
                ("System CPU Average", display(spring.systemCPUAveragePercent, suffix: "%")),
                ("System CPU Maximum", display(spring.systemCPUMaximumPercent, suffix: "%")),
                ("Available Processor Count", display(spring.availableProcessorCountMaximum)),
                ("Process Uptime Maximum", display(spring.processUptimeMaximumSeconds, suffix: " s")),
                ("Heap Used Average", display(spring.heapUsedAverageBytes, suffix: " bytes")),
                ("Heap Used Maximum", display(spring.heapUsedMaximumBytes, suffix: " bytes")),
                ("Heap Committed Average", display(spring.heapCommittedAverageBytes, suffix: " bytes")),
                ("Heap Committed Maximum", display(spring.heapCommittedMaximumBytes, suffix: " bytes")),
                ("Heap Maximum", display(spring.heapMaximumBytes, suffix: " bytes")),
                ("Non-Heap Used Average", display(spring.nonHeapUsedAverageBytes, suffix: " bytes")),
                ("Non-Heap Used Maximum", display(spring.nonHeapUsedMaximumBytes, suffix: " bytes")),
                ("Heap Usage Average", display(spring.heapUsageAveragePercent, suffix: "%")),
                ("Heap Usage Maximum", display(spring.heapUsageMaximumPercent, suffix: "%")),
                ("GC Pause Count Delta", display(spring.gcPauseCountDelta)),
                ("GC Pause Total", display(spring.gcPauseTotalMilliseconds, suffix: " ms")),
                ("GC Pause Maximum", display(spring.gcPauseMaximumMilliseconds, suffix: " ms")),
                ("GC Pause p95", display(spring.gcPauseP95Milliseconds, suffix: " ms")),
                ("GC Pause p99", display(spring.gcPauseP99Milliseconds, suffix: " ms")),
                ("GC Overhead", display(spring.gcOverheadPercent, suffix: "%")),
                ("Allocation Delta", display(spring.allocationBytesDelta, suffix: " bytes")),
                ("Allocation Rate", display(spring.allocationBytesPerSecond, suffix: " bytes/s")),
                ("Promoted Delta", display(spring.promotedBytesDelta, suffix: " bytes")),
                ("Promoted Rate", display(spring.promotedBytesPerSecond, suffix: " bytes/s")),
                ("Live Threads Maximum", display(spring.liveThreadsMaximum)),
                ("Peak Threads Maximum", display(spring.peakThreadsMaximum)),
                ("Daemon Threads Maximum", display(spring.daemonThreadsMaximum)),
                ("Started Threads Delta", display(spring.startedThreadsDelta)),
                ("Virtual Threads Maximum", display(spring.virtualThreadsMaximum)),
                ("Tomcat Current Average", display(spring.tomcatCurrentAverage)),
                ("Tomcat Current Maximum", display(spring.tomcatCurrentMaximum)),
                ("Tomcat Busy Maximum", display(spring.tomcatBusyMaximum)),
                ("Tomcat Configured Maximum", display(spring.tomcatConfiguredMaximum)),
                ("Tomcat Thread Utilization", display(spring.tomcatThreadUtilizationMaximumPercent, suffix: "%")),
                ("Server Request Count Delta", display(spring.serverRequestCountDelta)),
                ("Server Request Rate", display(spring.serverRequestRate, suffix: " req/s")),
                ("Server Error Count Delta", display(spring.serverErrorCountDelta)),
                ("Server Error Rate", display(spring.serverErrorRatePercent, suffix: "%")),
                ("Server Total Duration Delta", display(spring.serverTotalDurationDeltaMilliseconds, suffix: " ms")),
                ("Server Average Duration", display(spring.serverAverageDurationMilliseconds, suffix: " ms")),
                ("Server Maximum Duration", display(spring.serverMaximumDurationMilliseconds, suffix: " ms")),
                ("Server p95", display(spring.serverP95Milliseconds, suffix: " ms")),
                ("Server p99", display(spring.serverP99Milliseconds, suffix: " ms")),
                ("Counter Reset", spring.counterResetDetected ? "detected" : "false")
            ]
            lines += rows.map { markdownRow($0.0, $0.1) }
            if let hikari = spring.hikari {
                lines += [
                    "",
                    "#### Primary Hikari Pool",
                    "",
                    "| Metric | Value |",
                    "|:---|---:|"
                ]
                let hikariRows: [(String, String)] = [
                    ("Active Average", display(hikari.activeAverage)),
                    ("Active Maximum", display(hikari.activeMaximum)),
                    ("Minimum Connections", display(hikari.minimumConnections)),
                    ("Maximum Connections", display(hikari.maximumConnections)),
                    ("Idle Minimum", display(hikari.idleMinimum)),
                    ("Pending Average", display(hikari.pendingAverage)),
                    ("Pending Maximum", display(hikari.pendingMaximum)),
                    ("Utilization Maximum", display(hikari.utilizationMaximumPercent, suffix: "%")),
                    ("Timeout Delta", display(hikari.timeoutDelta)),
                    ("Acquire Count Delta", display(hikari.acquireCountDelta)),
                    ("Acquire Average", display(hikari.acquireAverageMilliseconds, suffix: " ms")),
                    ("Acquire Maximum", display(hikari.acquireMaximumMilliseconds, suffix: " ms")),
                    ("Usage Count Delta", display(hikari.usageCountDelta)),
                    ("Usage Average", display(hikari.usageAverageMilliseconds, suffix: " ms")),
                    ("Usage Maximum", display(hikari.usageMaximumMilliseconds, suffix: " ms")),
                    ("Creation Count Delta", display(hikari.creationCountDelta)),
                    ("Creation Average", display(hikari.creationAverageMilliseconds, suffix: " ms")),
                    ("Creation Maximum", display(hikari.creationMaximumMilliseconds, suffix: " ms"))
                ]
                lines += hikariRows.map { markdownRow($0.0, $0.1) }
            }
            if !spring.warnings.isEmpty {
                lines += ["", "**Warnings**"]
                lines += spring.warnings.map { "- \(markdownEscape($0))" }
            }
            lines.append("")
        }

        lines += ["## 그래프", "", "생성된 그래프는 결과 폴더의 `charts/` 상대경로를 사용합니다.", ""]
        for file in chartFiles {
            let metadata = chartMetadata(file)
            lines += [
                "### \(markdownEscape(metadata.title))",
                "",
                "![\(markdownEscape(metadata.title))](charts/\(file))",
                "",
                "\(markdownEscape(metadata.help))",
                ""
            ]
        }

        lines += [
            "## Step별 산출물",
            "",
            "| Step | Summary | Normalized Result | Spring Metrics | Integrated Time Series |",
            "|:---|:---|:---|:---|:---|"
        ]
        for step in result.steps {
            let directory = "steps/\(step.stepID)"
            lines.append(
                "| \(markdownEscape(step.stepID)) | [summary.json](\(directory)/summary.json) | [normalized-result.json](\(directory)/normalized-result.json) | [spring-metrics-summary.json](\(directory)/spring-metrics-summary.json) | [integrated-timeseries.json](\(directory)/integrated-timeseries.json) |"
            )
        }

        lines += [
            "",
            "## 분석 범위",
            "",
            "Spring Boot 메트릭은 JVM과 애플리케이션 내부 상태, HTTP 요청 및 Connection Pool 상태를 보여줍니다.",
            "",
            "MySQL 서버 내부 상태와 개별 SQL 병목은 포함하지 않습니다.",
            "",
            "외부 Prometheus 서버나 Grafana 없이 Swift 앱이 `/actuator/prometheus`를 직접 수집한 결과입니다."
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    private func markdownRow(_ name: String, _ value: String) -> String {
        "| \(markdownEscape(name)) | \(markdownEscape(value)) |"
    }

    private func reportHTML(_ result: LoadTestRunResult, chartFiles: [String]) -> String {
        let rows = result.steps.map { step in
            let k6 = step.k6
            let spring = step.spring
            let hikari = spring.hikari
            return """
            <tr><td>\(k6.targetRPS)</td><td>\(display(k6.actualRPS))</td><td>\(display(k6.p50Milliseconds))</td><td>\(display(k6.p95Milliseconds))</td>
            <td>\(display(k6.p99Milliseconds))</td><td>\(display(k6.errorRatePercent, suffix: "%"))</td>
            <td>\(display(k6.activeVUsMaximum))</td><td>\(display(k6.droppedIterations))</td><td>\(display(spring.processCPUMaximumPercent, suffix: "%"))</td>
            <td>\(display(spring.heapUsageMaximumPercent, suffix: "%"))</td><td>\(display(spring.gcPauseTotalMilliseconds, suffix: " ms"))</td>
            <td>\(display(hikari?.activeMaximum))/\(display(hikari?.maximumConnections))</td>
            <td>\(display(hikari?.pendingMaximum))</td><td>\(display(hikari?.acquireAverageMilliseconds, suffix: " ms"))</td>
            <td>\(display(spring.tomcatBusyMaximum))</td>
            <td>\(resultStatus(step))</td></tr>
            """
        }.joined(separator: "\n")
        let findings = result.steps.map { step in
            let warningItems = step.spring.warnings.map {
                "<li class=\"warning\">\(htmlEscape($0))</li>"
            }.joined()
            let findingItems = step.findings.isEmpty
                ? "<li>설정된 규칙에서 병목 후보가 감지되지 않았습니다.</li>"
                : step.findings.map { "<li class=\"\($0.severity.rawValue)\">\(htmlEscape($0.message))</li>" }.joined()
            return "<section><h3>\(htmlEscape(step.stepID))</h3><ul>\(warningItems)\(findingItems)</ul></section>"
        }.joined()
        let hikariRows = result.steps.flatMap { step -> [String] in
            var values = step.spring.hikariPools.keys.sorted().compactMap { pool -> String? in
                guard let summary = step.spring.hikariPools[pool] else { return nil }
                return "<tr><td>\(htmlEscape(step.stepID))</td><td>\(htmlEscape(pool))</td><td>\(display(summary.activeAverage))</td><td>\(display(summary.activeMaximum))</td><td>\(display(summary.minimumConnections))</td><td>\(display(summary.maximumConnections))</td><td>\(display(summary.pendingMaximum))</td><td>\(display(summary.utilizationMaximumPercent, suffix: "%"))</td></tr>"
            }
            if let total = step.spring.hikariTotal {
                values.append("<tr><td>\(htmlEscape(step.stepID))</td><td>Total</td><td>\(display(total.activeAverage))</td><td>\(display(total.activeMaximum))</td><td>\(display(total.minimumConnections))</td><td>\(display(total.maximumConnections))</td><td>\(display(total.pendingMaximum))</td><td>\(display(total.utilizationMaximumPercent, suffix: "%"))</td></tr>")
            }
            return values
        }.joined()
        let hikariSection = hikariRows.isEmpty ? "" : """
        <h2>Hikari Pool 비교</h2><div style="overflow:auto"><table><thead><tr><th>Step</th><th>Pool</th><th>Active Avg</th><th>Active Max</th><th>Configured Min</th><th>Configured Max</th><th>Pending Max</th><th>Utilization %</th></tr></thead><tbody>\(hikariRows)</tbody></table></div>
        """
        let charts = chartFiles.map {
            let metadata = chartMetadata($0)
            let chartClass = $0.hasPrefix("timeseries-") ? "timeline-chart" : "capacity-chart"
            return """
            <figure class="\(chartClass)"><img src="charts/\(htmlEscape($0))" alt="\(htmlEscape(metadata.title))"><figcaption><span>\(htmlEscape(metadata.title))</span><button type="button" class="chart-info" aria-label="\(htmlEscape(metadata.title)) 설명">ⓘ<span class="chart-tooltip" role="tooltip">\(htmlEscape(metadata.help))</span></button></figcaption></figure>
            """
        }.joined()
        let notice = result.metricsNotice.map { "<aside>\(htmlEscape($0))</aside>" } ?? ""
        return """
        <!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <title>Load Test \(htmlEscape(result.runID))</title><style>
        :root{color-scheme:light;--page:#f4f5f8;--surface:#fff;--border:#e1e4ea;--text:#17191d;--muted:#646a73;--accent:#4f46e5;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
        *{box-sizing:border-box}body{max-width:1500px;margin:auto;padding:36px;background:var(--page);color:var(--text);line-height:1.5}h1{margin:0 0 4px;font-size:32px;letter-spacing:-.02em}h2{margin:36px 0 12px;font-size:21px}h3{margin-bottom:6px}body>p:first-of-type{color:var(--muted);margin-top:0}
        table{border-collapse:separate;border-spacing:0;width:100%;font-variant-numeric:tabular-nums;background:var(--surface);border:1px solid var(--border);border-radius:12px;overflow:hidden}th,td{padding:10px 12px;border-bottom:1px solid var(--border);text-align:right;white-space:nowrap}tr:last-child td{border-bottom:0}th{position:sticky;top:0;background:#f8f9fb;color:#4c515a;font-size:13px}
        .charts{display:grid;grid-template-columns:repeat(auto-fit,minmax(520px,1fr));gap:18px}.charts figure{margin:0;padding:12px;background:var(--surface);border:1px solid var(--border);border-radius:14px;box-shadow:0 4px 14px #1111}.charts figure.timeline-chart{grid-column:1/-1}.charts img{display:block;width:100%;height:auto;border-radius:9px}figcaption{display:flex;align-items:center;gap:7px;padding:10px 4px 2px;text-align:left;color:var(--muted);font-size:13px;font-weight:600}
        .chart-info{position:relative;border:0;background:transparent;color:var(--accent);font:inherit;line-height:1;cursor:help;padding:2px}.chart-tooltip{position:absolute;z-index:10;left:0;bottom:calc(100% + 8px);width:min(420px,75vw);padding:10px 12px;border:1px solid var(--border);border-radius:9px;background:#17191d;color:#fff;text-align:left;font-size:12px;font-weight:400;line-height:1.5;white-space:normal;box-shadow:0 8px 24px #0003;opacity:0;visibility:hidden;pointer-events:none;transition:opacity .12s ease}.chart-info:hover .chart-tooltip,.chart-info:focus-visible .chart-tooltip{opacity:1;visibility:visible}
        aside{padding:14px 16px;background:#fff7df;color:#6b4d00;border:1px solid #f1d994;border-radius:10px}.critical{color:#b42318}.warning{color:#b54708}code{overflow-wrap:anywhere;color:var(--accent)}section{padding:2px 0}
        </style></head><body><h1>Spring + k6 Load Test</h1><p>Run ID: <code>\(htmlEscape(result.runID))</code></p>\(notice)
        <h2>Step 비교</h2><div style="overflow:auto"><table><thead><tr><th>Target</th><th>Actual</th><th>p50 ms</th><th>p95 ms</th><th>p99 ms</th><th>Error %</th><th>Active VUs</th><th>Dropped</th><th>App CPU %</th><th>Heap %</th><th>GC Pause</th><th>Hikari Active/Max</th><th>Pending</th><th>Acquire</th><th>Tomcat Busy</th><th>Result</th></tr></thead><tbody>\(rows)</tbody></table></div>
        \(hikariSection)<h2>그래프</h2><div class="charts">\(charts)</div><h2>자동 분석</h2>\(findings)
        <h2>분석 범위</h2><p>Spring Boot 메트릭은 JVM과 애플리케이션 내부 상태, HTTP 요청 및 Connection Pool 상태를 보여줍니다.</p><p><strong>MySQL 서버 내부 상태와 개별 SQL 병목은 포함하지 않습니다.</strong></p>
        </body></html>
        """
    }

    private func chartMetadata(_ file: String) -> (title: String, help: String) {
        let metadata: [String: (title: String, help: String)] = [
            "capacity-latency.png": (
                "실제 RPS와 p95/p99 지연 시간",
                "X축은 k6 Actual RPS입니다. p95/p99는 각각 요청의 95%/99%가 해당 시간 안에 끝났다는 뜻이며, 처리량 증가 시 급격히 상승하면 포화 구간일 수 있습니다."
            ),
            "capacity-cpu.png": (
                "실제 RPS와 Process/System CPU",
                "Process CPU는 JVM 프로세스, System CPU는 호스트 전체의 단계별 최대 사용률입니다. 처리량 증가와 함께 100%에 가까워지면 CPU 병목 가능성이 있습니다."
            ),
            "capacity-heap.png": (
                "실제 RPS와 Heap 사용률",
                "각 부하 단계에서 JVM 최대 Heap 대비 사용량의 최댓값입니다. 높은 값이 유지되거나 단계마다 상승하면 메모리 압박을 확인해야 합니다."
            ),
            "capacity-gc.png": (
                "실제 RPS와 GC pause",
                "각 부하 단계 동안 GC로 애플리케이션 실행이 멈춘 누적 시간입니다. 처리량과 함께 증가하고 지연도 상승하면 GC 압박 가능성이 있습니다."
            ),
            "capacity-hikari.png": (
                "실제 RPS와 Hikari 사용률",
                "Active connection / Configured Max의 단계별 최대 비율입니다. 100%에 가까우면서 Pending이나 획득 시간이 증가하면 DB connection pool 포화를 의심할 수 있습니다."
            ),
            "capacity-hikari-pending.png": (
                "실제 RPS와 Hikari 대기",
                "DB connection을 얻지 못해 기다린 스레드 수의 단계별 최댓값입니다. 0보다 큰 값이 반복되면 pool 크기와 느린 SQL을 함께 확인해야 합니다."
            ),
            "capacity-hikari-acquire.png": (
                "실제 RPS와 Hikari 연결 획득 시간",
                "HikariCP에서 DB connection을 빌리는 데 걸린 단계별 평균 시간입니다. 처리량 증가에 따라 상승하면 connection 경합 또는 DB 지연 가능성이 있습니다."
            ),
            "capacity-tomcat.png": (
                "실제 RPS와 Tomcat thread 사용률",
                "Tomcat 최대 worker thread 대비 busy thread의 단계별 최대 비율입니다. 100%에 가까우면 요청이 thread를 기다리며 지연될 수 있습니다."
            ),
            "timeseries-rps-cpu.png": (
                "처리량과 Process CPU 타임라인",
                "동일한 시간축에서 k6 Actual RPS와 JVM Process CPU를 비교합니다. CPU 포화와 동시에 Actual RPS가 꺾이는지 확인합니다."
            ),
            "timeseries-latency-hikari.png": (
                "지연 시간과 Hikari 대기 타임라인",
                "p95/p99 응답 시간과 DB connection을 기다리는 스레드 수를 비교합니다. 같은 시점에 상승하면 connection pool 또는 SQL 병목 후보입니다."
            ),
            "timeseries-latency-hikari-utilization.png": (
                "지연 시간과 Hikari 사용률 타임라인",
                "p95/p99 응답 시간과 Active connection / Configured Max 비율을 비교합니다. 사용률이 100%에 가까워질 때 지연도 상승하는지 확인합니다."
            ),
            "timeseries-heap-gc.png": (
                "Heap과 GC pause 타임라인",
                "JVM Heap 사용률과 직전 Spring Metrics 수집 이후 증가한 GC pause 시간을 비교합니다. Heap 상승과 반복적인 pause spike가 함께 나타나는지 확인합니다."
            ),
            "timeseries-tomcat.png": (
                "Tomcat thread 타임라인",
                "Busy는 요청 처리 중인 Tomcat worker thread, Max는 설정된 최대 thread 수입니다. Busy가 Max에 근접하면 thread 포화 가능성이 있습니다."
            ),
            "timeseries-hikari-pool.png": (
                "Hikari connection 타임라인",
                "Active는 사용 중, Idle은 대기 중, Max는 설정된 최대 DB connection 수입니다. Active가 Max에 붙고 Idle이 0에 가까우면 pool 여유가 없습니다."
            ),
            "timeseries-hikari-acquire.png": (
                "Hikari 연결 획득 시간 타임라인",
                "각 Spring Metrics 수집 구간에서 완료된 DB connection 획득의 평균 시간입니다. Hikari 사용률, Pending, 응답 지연과 같은 시점에 상승하는지 확인합니다."
            ),
            "timeseries-server-rate.png": (
                "서버 요청 처리량 타임라인",
                "Spring HTTP 요청 counter 증가량을 수집 간격으로 나눈 서버 처리 RPS입니다. k6 Actual RPS와 차이가 크면 실패, 누락 또는 서버 병목을 확인해야 합니다."
            )
        ]
        return metadata[file] ?? (file, "그래프의 축과 범례를 함께 비교해 부하 증가에 따른 지표 변화를 확인합니다.")
    }

    private func renderCharts(
        result: LoadTestRunResult,
        integratedTimeSeries: [String: [IntegratedTimeSeriesPoint]],
        directory: URL
    ) throws -> [String] {
        let renderer = ChartImageRenderer()
        let steps = result.steps
        let x: (CombinedStepResult) -> Double? = { $0.k6.actualRPS }
        let actualRPSValues = steps.compactMap(\.k6.actualRPS).filter(\.isFinite)
        let capacityXDomain = actualRPSValues.min().flatMap { minimum in
            actualRPSValues.max().map { minimum...$0 }
        }
        let capacity: [(String, String, [ReportChartSeries])] = [
            ("capacity-latency.png", "Actual RPS vs p95/p99", [
                series("p95 ms", .systemBlue, steps, x: x) { $0.k6.p95Milliseconds },
                series("p99 ms", .systemPurple, steps, x: x) { $0.k6.p99Milliseconds }
            ]),
            ("capacity-cpu.png", "Actual RPS vs Process/System CPU", [
                series("Process CPU %", .systemRed, steps, x: x) { $0.spring.processCPUMaximumPercent },
                series("System CPU %", .systemOrange, steps, x: x) { $0.spring.systemCPUMaximumPercent }
            ]),
            ("capacity-heap.png", "Actual RPS vs Heap Usage", [
                series("Heap %", .systemGreen, steps, x: x) { $0.spring.heapUsageMaximumPercent }
            ]),
            ("capacity-gc.png", "Actual RPS vs GC Pause Total", [
                series("GC Pause ms", .systemPink, steps, x: x) { $0.spring.gcPauseTotalMilliseconds }
            ]),
            ("capacity-hikari.png", "Actual RPS vs Hikari Utilization", [
                series("Hikari %", .systemIndigo, steps, x: x) { $0.spring.hikari?.utilizationMaximumPercent }
            ]),
            ("capacity-hikari-pending.png", "Actual RPS vs Hikari Pending", [
                series("Pending", .systemYellow, steps, x: x) { $0.spring.hikari?.pendingMaximum }
            ]),
            ("capacity-hikari-acquire.png", "Actual RPS vs Hikari Acquire Time", [
                series("Acquire ms", .systemTeal, steps, x: x) { $0.spring.hikari?.acquireAverageMilliseconds }
            ]),
            ("capacity-tomcat.png", "Actual RPS vs Tomcat Thread Utilization", [
                series("Tomcat %", .systemBrown, steps, x: x) { $0.spring.tomcatThreadUtilizationMaximumPercent }
            ])
        ]
        var files: [String] = []
        for (file, title, series) in capacity {
            let percentDomain: ClosedRange<Double>? = [
                "capacity-cpu.png", "capacity-heap.png", "capacity-hikari.png", "capacity-tomcat.png"
            ].contains(file) ? 0...100 : nil
            try renderer.render(
                title: title,
                xLabel: "Actual RPS",
                xDomain: capacityXDomain,
                leftLabel: series.first?.name ?? "Value",
                leftDomain: percentDomain,
                series: series,
                to: directory.appendingPathComponent(file)
            )
            files.append(file)
        }

        let timeline: [(String, String, String, String?, [ReportChartSeries])] = [
            ("timeseries-rps-cpu.png", "Time vs k6 Actual RPS + Process CPU", "Actual RPS", "Process CPU %", [
                k6TimelineSeries("Actual RPS", .systemBlue, .left, steps, startedAt: result.startedAt) { $0.actualRPS },
                timelineSeries("Process CPU %", .systemRed, .right, steps, integratedTimeSeries) { $0.processCPUPercent }
            ]),
            ("timeseries-latency-hikari.png", "Time vs k6 p95/p99 + Hikari Pending", "Latency ms", "Pending", [
                k6TimelineSeries("p95 ms", .systemBlue, .left, steps, startedAt: result.startedAt) { $0.p95Milliseconds },
                k6TimelineSeries("p99 ms", .systemPurple, .left, steps, startedAt: result.startedAt) { $0.p99Milliseconds },
                timelineSeries("Pending", .systemOrange, .right, steps, integratedTimeSeries) { $0.hikariPending }
            ]),
            ("timeseries-latency-hikari-utilization.png", "Time vs k6 p95/p99 + Hikari Utilization", "Latency ms", "Hikari %", [
                k6TimelineSeries("p95 ms", .systemBlue, .left, steps, startedAt: result.startedAt) { $0.p95Milliseconds },
                k6TimelineSeries("p99 ms", .systemPurple, .left, steps, startedAt: result.startedAt) { $0.p99Milliseconds },
                timelineSeries("Hikari %", .systemIndigo, .right, steps, integratedTimeSeries) { $0.hikariUtilizationPercent }
            ]),
            ("timeseries-heap-gc.png", "Time vs Heap Usage + GC Pause", "Heap %", "GC Pause ms", [
                timelineSeries("Heap %", .systemGreen, .left, steps, integratedTimeSeries) { $0.heapUsagePercent },
                timelineSeries("GC Pause ms", .systemPink, .right, steps, integratedTimeSeries) { $0.gcPauseMilliseconds }
            ]),
            ("timeseries-tomcat.png", "Time vs Tomcat Busy/Max", "Threads", nil, [
                timelineSeries("Busy", .systemOrange, .left, steps, integratedTimeSeries) { $0.tomcatBusy },
                timelineSeries("Max", .systemGray, .left, steps, integratedTimeSeries) { $0.tomcatMaximum }
            ]),
            ("timeseries-hikari-pool.png", "Time vs Hikari Active/Idle/Max", "Connections", nil, [
                timelineSeries("Active", .systemRed, .left, steps, integratedTimeSeries) { $0.hikariActive },
                timelineSeries("Idle", .systemGreen, .left, steps, integratedTimeSeries) { $0.hikariIdle },
                timelineSeries("Max", .systemGray, .left, steps, integratedTimeSeries) { $0.hikariMaximum }
            ]),
            ("timeseries-hikari-acquire.png", "Time vs Hikari Acquire Time", "Acquire ms", nil, [
                timelineSeries("Acquire ms", .systemTeal, .left, steps, integratedTimeSeries) { $0.hikariAcquireMilliseconds }
            ]),
            ("timeseries-server-rate.png", "Time vs Server Request Rate", "Requests/s", nil, [
                timelineSeries("Server RPS", .systemBlue, .left, steps, integratedTimeSeries) { $0.serverRequestRate }
            ])
        ]
        let k6Elapsed = steps.flatMap(\.k6.timeSeries).map {
            max(0, $0.timestamp.timeIntervalSince(result.startedAt))
        }
        let springElapsed = integratedTimeSeries.values.flatMap { $0 }.map(\.elapsedSeconds)
        let maximumElapsed = (k6Elapsed + springElapsed).filter(\.isFinite).max() ?? 1
        let timelineXDomain = 0...max(1, maximumElapsed)
        for (file, title, left, right, series) in timeline {
            let leftDomain: ClosedRange<Double>? = file == "timeseries-heap-gc.png" ? 0...100 : nil
            let rightDomain: ClosedRange<Double>? = [
                "timeseries-rps-cpu.png", "timeseries-latency-hikari-utilization.png"
            ].contains(file) ? 0...100 : nil
            try renderer.render(
                title: title,
                xLabel: "Monotonic elapsed seconds",
                xDomain: timelineXDomain,
                leftLabel: left,
                rightLabel: right,
                leftDomain: leftDomain,
                rightDomain: rightDomain,
                series: series,
                to: directory.appendingPathComponent(file)
            )
            files.append(file)
        }
        return files
    }

    private func series(
        _ name: String,
        _ color: NSColor,
        _ steps: [CombinedStepResult],
        x: (CombinedStepResult) -> Double?,
        y: (CombinedStepResult) -> Double?
    ) -> ReportChartSeries {
        ReportChartSeries(
            name: name,
            color: color,
            axis: .left,
            points: steps.compactMap { step in
                guard let x = x(step), let y = y(step) else { return nil }
                return (x, y)
            }
        )
    }

    private func timelineSeries(
        _ name: String,
        _ color: NSColor,
        _ axis: ReportChartSeries.Axis,
        _ steps: [CombinedStepResult],
        _ pointsByStep: [String: [IntegratedTimeSeriesPoint]],
        value: (IntegratedTimeSeriesPoint) -> Double?
    ) -> ReportChartSeries {
        ReportChartSeries(
            name: name,
            color: color,
            axis: axis,
            segments: steps.flatMap { step in
                contiguousSegments(pointsByStep[step.stepID] ?? [], x: { $0.elapsedSeconds }, value: value)
            }
        )
    }

    private func k6TimelineSeries(
        _ name: String,
        _ color: NSColor,
        _ axis: ReportChartSeries.Axis,
        _ steps: [CombinedStepResult],
        startedAt: Date,
        value: (K6TimeSeriesPoint) -> Double?
    ) -> ReportChartSeries {
        ReportChartSeries(
            name: name,
            color: color,
            axis: axis,
            segments: steps.flatMap { step in
                contiguousSegments(
                    step.k6.timeSeries,
                    x: { max(0, $0.timestamp.timeIntervalSince(startedAt)) },
                    value: value
                )
            }
        )
    }

    private func contiguousSegments<Point>(
        _ points: [Point],
        x: (Point) -> Double,
        value: (Point) -> Double?
    ) -> [[(x: Double, y: Double)]] {
        var segments: [[(x: Double, y: Double)]] = []
        var current: [(x: Double, y: Double)] = []
        for point in points {
            guard let y = value(point), y.isFinite else {
                if !current.isEmpty { segments.append(current) }
                current = []
                continue
            }
            let xValue = x(point)
            guard xValue.isFinite else { continue }
            current.append((xValue, y))
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }

    private func manifest(configuration: LoadTestConfiguration, runID: String) -> SanitizedManifest {
        let redactor = SecretRedactor(headers: configuration.springMetrics.headers)
        return SanitizedManifest(
            schemaVersion: 2,
            runID: runID,
            scriptPath: configuration.scriptURL.lastPathComponent,
            targetRPS: configuration.targetRPS,
            loadDurationSeconds: configuration.loadDurationSeconds,
            baselineDurationSeconds: configuration.baselineDurationSeconds,
            cooldownDurationSeconds: configuration.cooldownDurationSeconds,
            metricsEnabled: configuration.springMetrics.enabled,
            metricsEndpoint: sanitizedURL(configuration.springMetrics.endpointURL),
            scrapeIntervalSeconds: configuration.springMetrics.scrapeIntervalSeconds,
            metricsRequired: configuration.springMetrics.required,
            saveRawScrapes: configuration.springMetrics.saveRawScrapes,
            primaryHikariPool: configuration.springMetrics.primaryHikariPool,
            primaryServerURI: configuration.springMetrics.primaryServerURI,
            headers: redactor.sanitizedHeaders(configuration.springMetrics.headers)
        )
    }

    private func sanitizedURL(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "<invalid>" }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.string ?? "<invalid>"
    }

    private func jsonEncoder(pretty: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "+Inf",
            negativeInfinity: "-Inf",
            nan: "NaN"
        )
        if pretty { encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] }
        return encoder
    }

    private func csv(_ value: Double?) -> String {
        value.map { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? ""
    }

    private func display(_ value: Double?, suffix: String = "") -> String {
        value.map {
            String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0) + suffix
        } ?? "N/A"
    }

    private func resultStatus(_ step: CombinedStepResult) -> String {
        let k6NeedsReview = step.k6.exitCode != 0
            || (step.k6.errorRatePercent ?? 0) > 0
            || (step.k6.droppedIterations ?? 0) > 0
        return k6NeedsReview
            || !step.findings.isEmpty
            || !step.spring.warnings.isEmpty
            || step.spring.counterResetDetected
            ? "REVIEW"
            : "PASS"
    }

    private func iso8601(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    private func htmlEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func markdownEscape(_ text: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "\\": escaped += "&#92;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "`": escaped += "&#96;"
            case "*": escaped += "&#42;"
            case "_": escaped += "&#95;"
            case "[": escaped += "&#91;"
            case "]": escaped += "&#93;"
            case "#": escaped += "&#35;"
            case "|": escaped += "\\|"
            case "\r", "\n", "\t":
                if escaped.last != " " { escaped.append(" ") }
            default: escaped.append(character)
            }
        }
        return escaped
    }
}

private struct SpringComparisonEntry: Codable {
    let stepID: String
    let targetRPS: Int
    let actualRPS: Double?
    let spring: SpringStepSummary
}

private struct SanitizedManifest: Codable {
    let schemaVersion: Int
    let runID: String
    let scriptPath: String
    let targetRPS: [Int]
    let loadDurationSeconds: Double
    let baselineDurationSeconds: Double
    let cooldownDurationSeconds: Double
    let metricsEnabled: Bool
    let metricsEndpoint: String
    let scrapeIntervalSeconds: Double
    let metricsRequired: Bool
    let saveRawScrapes: Bool
    let primaryHikariPool: String?
    let primaryServerURI: String?
    let headers: [String: String]
}

private extension String {
    var wrappedAsTableRow: String { "| " + self + " |" }
}
