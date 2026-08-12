import AppKit
import Darwin
import XCTest
@testable import LoadTestCore

final class LoadTestCoreTests: XCTestCase {

    func testK6ExecutableResolverFindsExecutableFromPath() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let executable = directory.appendingPathComponent("k6")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(FileManager.default.createFile(atPath: executable.path, contents: Data()))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: executable.path
        )

        let resolved = K6ExecutableResolver.resolve(environment: ["PATH": directory.path])

        XCTAssertEqual(resolved, executable)
    }

    func testK6RunnerDoesNotInheritUnapprovedParentEnvironment() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("k6-environment-\(UUID().uuidString)", isDirectory: true)
        let executable = root.appendingPathComponent("fake-k6.sh")
        let script = root.appendingPathComponent("fixture.js")
        let marker = root.appendingPathComponent("environment.txt")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fakeK6 = #"""
        #!/bin/sh
        printf '%s|%s|%s' "${LOAD_TEST_PARENT_SECRET-unset}" "$EXPLICIT_VALUE" "$RATE" > "$MARKER_PATH"
        """#
        try Data(fakeK6.utf8).write(to: executable)
        try Data("export default function () {}".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        setenv("LOAD_TEST_PARENT_SECRET", "TEST_ONLY_PARENT_VALUE", 1)
        defer { unsetenv("LOAD_TEST_PARENT_SECRET") }

        let configuration = LoadTestConfiguration(
            k6ExecutableURL: executable,
            scriptURL: script,
            resultRootURL: root,
            targetRPS: [42],
            loadDurationSeconds: 1,
            cooldownDurationSeconds: 0,
            additionalEnvironment: [
                "EXPLICIT_VALUE": "allowed",
                "MARKER_PATH": marker.path
            ]
        )

        let result = try await K6ProcessRunner().run(
            configuration: configuration,
            targetRPS: 42,
            stepDirectory: root
        )

        XCTAssertEqual(result.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "unset|allowed|42")
    }

    func testPrometheusParserSupportsMetadataLabelsSpecialNumbersScientificNotationAndTimestamp() throws {
        let text = #"""
        # HELP process_cpu_usage Process CPU usage
        # TYPE process_cpu_usage gauge
        process_cpu_usage 9.1e-1 1700000000123
        escaped_metric{method="GET",note="say \"hi\"\n",path="C:\\tmp"} 1.25e+2
        nan_metric NaN
        positive_inf_metric +Inf
        negative_inf_metric -Inf
        malformed_metric{broken 1
        """#

        let document = PrometheusTextParser().parse(text)

        XCTAssertEqual(document.metadata["process_cpu_usage"]?.type, .gauge)
        XCTAssertEqual(document.metadata["process_cpu_usage"]?.help, "Process CPU usage")

        let cpu = try XCTUnwrap(document.samples(named: "process_cpu_usage").first)
        XCTAssertEqual(cpu.value, 0.91, accuracy: 0.000_001)
        XCTAssertEqual(cpu.timestamp, 1_700_000_000_123)

        let escaped = try XCTUnwrap(document.samples(named: "escaped_metric").first)
        XCTAssertEqual(escaped.labels["method"], "GET")
        XCTAssertEqual(escaped.labels["note"], "say \"hi\"\n")
        XCTAssertEqual(escaped.labels["path"], "C:\\tmp")
        XCTAssertEqual(escaped.value, 125, accuracy: 0.000_001)

        XCTAssertTrue(try XCTUnwrap(document.samples(named: "nan_metric").first).value.isNaN)
        XCTAssertEqual(try XCTUnwrap(document.samples(named: "positive_inf_metric").first).value, .infinity)
        XCTAssertEqual(try XCTUnwrap(document.samples(named: "negative_inf_metric").first).value, -.infinity)
        XCTAssertEqual(document.warnings.count, 1)
        XCTAssertEqual(document.warnings.first?.line, 8)
    }

    func testPrometheusLabelParserRejectsMalformedInput() {
        XCTAssertThrowsError(try PrometheusTextParser().parseLabels(#"method="GET" broken="value""#))
        XCTAssertThrowsError(try PrometheusTextParser().parseLabels(#"method="unterminated"#))
    }

    func testPrometheusFixturesCoverDiscoveryAndMissingMetricVariants() throws {
        let parser = PrometheusTextParser()
        let discoveryService = SpringMetricDiscoveryService()
        let normalizer = SpringMetricsNormalizer()

        let normal = parser.parse(try fixture("normal", extension: "prom"))
        let normalDiscovery = discoveryService.discover(in: normal)
        let normalSnapshot = normalizer.normalize(normal, discovery: normalDiscovery)
        assertApproximatelyEqual(normalSnapshot.processCPUPercent, 42)
        XCTAssertEqual(normalDiscovery.hikariPools, ["HikariPool-1"])
        XCTAssertEqual(normalDiscovery.serverURIs, ["/api/items"])

        let pools = parser.parse(try fixture("multiple-pools", extension: "prom"))
        let poolsSnapshot = normalizer.normalize(pools, discovery: discoveryService.discover(in: pools))
        XCTAssertEqual(Set(poolsSnapshot.hikariPools.keys), ["primary", "reporting"])

        let noTomcat = parser.parse(try fixture("no-tomcat", extension: "prom"))
        XCTAssertNil(normalizer.normalize(noTomcat, discovery: discoveryService.discover(in: noTomcat)).tomcatBusyThreads)
        let noHikari = parser.parse(try fixture("no-hikari", extension: "prom"))
        XCTAssertTrue(normalizer.normalize(noHikari, discovery: discoveryService.discover(in: noHikari)).hikariPools.isEmpty)

        let special = parser.parse(try fixture("nan-inf", extension: "prom"))
        XCTAssertNil(normalizer.normalize(special, discovery: discoveryService.discover(in: special)).processCPUPercent)
        XCTAssertGreaterThan(parser.parse(try fixture("malformed", extension: "prom")).warnings.count, 0)

        let http = parser.parse(try fixture("multiple-http-labels", extension: "prom"))
        let httpSnapshot = normalizer.normalize(http, discovery: discoveryService.discover(in: http))
        XCTAssertEqual(httpSnapshot.httpServer.requestCount, 158)
        XCTAssertEqual(httpSnapshot.httpServer.errorCount, 5)

        for name in ["hikari-pending", "high-cpu", "gc-increase", "counter-reset"] {
            XCTAssertFalse(parser.parse(try fixture(name, extension: "prom")).samples.isEmpty)
        }
        let missingScrapes = try JSONSerialization.jsonObject(
            with: Data(try fixture("missing-scrapes", extension: "json").utf8)
        ) as? [String: Any]
        XCTAssertEqual((missingScrapes?["samples"] as? [[String: Any]])?.count, 4)
    }

    func testK6ResultParserBuildsSummaryAndPerSecondSeries() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("k6-parser-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("timeseries.json")
        let lines = [
            #"{"type":"Point","metric":"http_reqs","data":{"time":"2026-08-10T23:59:59.100Z","value":1,"tags":{"group":"::setup"}}}"#,
            k6Line(metric: "http_reqs", time: "2026-08-11T00:00:00.100Z", value: 1),
            k6Line(metric: "http_reqs", time: "2026-08-11T00:00:00.300Z", value: 1),
            k6Line(metric: "http_reqs", time: "2026-08-11T00:00:01.100Z", value: 1),
            k6Line(metric: "http_reqs", time: "2026-08-11T00:00:01.300Z", value: 1),
            k6Line(metric: "http_req_duration", time: "2026-08-11T00:00:00.100Z", value: 10),
            k6Line(metric: "http_req_duration", time: "2026-08-11T00:00:00.300Z", value: 20),
            k6Line(metric: "http_req_duration", time: "2026-08-11T00:00:01.100Z", value: 30),
            k6Line(metric: "http_req_failed", time: "2026-08-11T00:00:00.100Z", value: 0),
            k6Line(metric: "http_req_failed", time: "2026-08-11T00:00:01.100Z", value: 1),
            k6Line(metric: "vus", time: "2026-08-11T00:00:00.100Z", value: 3),
            k6Line(metric: "vus", time: "2026-08-11T00:00:01.100Z", value: 5),
            k6Line(metric: "vus_max", time: "2026-08-11T00:00:00.100Z", value: 1_000),
            k6Line(metric: "dropped_iterations", time: "2026-08-11T00:00:01.100Z", value: 2)
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-08-11T00:00:00Z"))

        let summary = try K6ResultParser().parse(
            timeseriesURL: url,
            targetRPS: 3,
            loadStartedAt: start,
            durationSeconds: 2,
            exitCode: 99
        )

        assertApproximatelyEqual(summary.actualRPS, 2)
        assertApproximatelyEqual(summary.p50Milliseconds, 20)
        assertApproximatelyEqual(summary.errorRatePercent, 50)
        assertApproximatelyEqual(summary.activeVUsMaximum, 5)
        assertApproximatelyEqual(summary.droppedIterations, 2)
        XCTAssertEqual(summary.exitCode, 99)
        XCTAssertEqual(summary.timeSeries.count, 2)
        assertApproximatelyEqual(summary.timeSeries[0].actualRPS, 2)
        assertApproximatelyEqual(summary.timeSeries[1].actualRPS, 2)
    }

    func testFixtureBasedOrchestratorCreatesCompleteK6OnlyReportWithoutExternalLoad() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("orchestrator-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fakeK6 = root.appendingPathComponent("fake-k6.sh")
        let script = root.appendingPathComponent("fixture.js")
        let fakeK6Source = #"""
        #!/bin/sh
        summary=""
        output=""
        while [ "$#" -gt 0 ]; do
          case "$1" in
            --summary-export) summary="$2"; shift 2 ;;
            --out) output="${2#json=}"; shift 2 ;;
            *) shift ;;
          esac
        done
        timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
        printf '{}\n' > "$summary"
        printf '{"type":"Point","metric":"http_reqs","data":{"time":"%s","value":1}}\n' "$timestamp" > "$output"
        printf '{"type":"Point","metric":"http_req_duration","data":{"time":"%s","value":12}}\n' "$timestamp" >> "$output"
        printf '{"type":"Point","metric":"http_req_failed","data":{"time":"%s","value":0}}\n' "$timestamp" >> "$output"
        printf '{"type":"Point","metric":"vus","data":{"time":"%s","value":1}}\n' "$timestamp" >> "$output"
        """#
        try Data(fakeK6Source.utf8).write(to: fakeK6)
        try Data("export default function () {}".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeK6.path)

        let result = try await LoadTestOrchestrator().run(configuration: LoadTestConfiguration(
            k6ExecutableURL: fakeK6,
            scriptURL: script,
            resultRootURL: root,
            targetRPS: [10],
            loadDurationSeconds: 1,
            baselineDurationSeconds: 0,
            cooldownDurationSeconds: 0,
            springMetrics: SpringMetricsConfiguration(enabled: false)
        ))

        XCTAssertEqual(result.steps.count, 1)
        XCTAssertTrue(result.steps[0].findings.isEmpty)
        XCTAssertNil(result.metricsNotice)
        let run = root.appendingPathComponent(result.runID)
        for relativePath in [
            "comparison.csv", "comparison.json", "spring-comparison.json", "run-result.json", "run-record.json",
            "report.html", "report.md", "summary.md", ".load-test-report-complete",
            "steps/001_10rps/summary.json", "steps/001_10rps/timeseries.json",
            "steps/001_10rps/normalized-result.json", "steps/001_10rps/spring-metrics.jsonl",
            "steps/001_10rps/spring-metrics-summary.json", "steps/001_10rps/spring-scrape-errors.log",
            "steps/001_10rps/stdout.log", "steps/001_10rps/stderr.log"
        ] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: run.appendingPathComponent(relativePath).path), relativePath)
        }
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: run.appendingPathComponent("charts").path)
                .filter { $0.hasSuffix(".png") }.count,
            16
        )
        XCTAssertTrue(try imageContainsDominantColor(
            at: run.appendingPathComponent("charts/timeseries-rps-cpu.png"),
            channel: 2
        ), "k6-only 타임라인에도 Actual RPS가 그려져야 합니다.")
    }

    func testChartImageRendererDrawsSinglePointOnRightAxis() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chart-single-point-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }

        try ChartImageRenderer().render(
            title: "Right axis only",
            xLabel: "Time",
            leftLabel: "Missing",
            rightLabel: "Value",
            series: [
                ReportChartSeries(
                    name: "Single point",
                    color: .systemRed,
                    axis: .right,
                    points: [(5, 50)]
                )
            ],
            to: url
        )

        XCTAssertTrue(try imageContainsDominantColor(at: url, channel: 0))
    }

    func testStableChartScaleUsesFiniteValuesAndNiceStep() {
        let scale = StableChartScale.make(values: [.nan, .infinity, 12, 18])

        XCTAssertEqual(scale.domain.lowerBound, 0)
        XCTAssertGreaterThanOrEqual(scale.domain.upperBound, 18)
        XCTAssertEqual(scale.step, 5, accuracy: 0.000_001)
        XCTAssertEqual(scale.ticks, [0, 5, 10, 15, 20, 25])
        XCTAssertTrue(scale.ticks.allSatisfy(\.isFinite))

        let broad = StableChartScale.make(values: [0, 100])
        let intervalCount = broad.ticks.count - 1
        XCTAssertTrue((4...7).contains(intervalCount))
    }

    func testStableChartScaleHandlesEmptyAndVerySmallValues() {
        let empty = StableChartScale.make(values: [])
        XCTAssertEqual(empty.domain, 0...1)
        XCTAssertTrue(empty.ticks.allSatisfy(\.isFinite))

        let small = StableChartScale.make(values: [1e-12])
        XCTAssertTrue(small.domain.lowerBound.isFinite)
        XCTAssertTrue(small.domain.upperBound.isFinite)
        XCTAssertGreaterThan(small.domain.upperBound, 1e-12)
        XCTAssertTrue(small.ticks.allSatisfy(\.isFinite))
    }

    func testStableChartScaleKeepsPercentDomainFixed() {
        let scale = StableChartScale.percent

        XCTAssertEqual(scale.domain, 0...100)
        XCTAssertEqual(scale.ticks, [0, 20, 40, 60, 80, 100])
        XCTAssertEqual(scale.step, 20, accuracy: 0.000_001)
    }

    func testFixtureBasedSpringCollectorCreatesIntegratedReportWithoutServer() async throws {
        PrometheusFixtureURLProtocol.reset()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spring-orchestrator-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fakeK6 = root.appendingPathComponent("fake-k6.sh")
        let script = root.appendingPathComponent("fixture.js")
        let fakeK6Source = #"""
        #!/bin/sh
        summary=""
        output=""
        while [ "$#" -gt 0 ]; do
          case "$1" in
            --summary-export) summary="$2"; shift 2 ;;
            --out) output="${2#json=}"; shift 2 ;;
            *) shift ;;
          esac
        done
        sleep 1
        timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
        printf '{}\n' > "$summary"
        printf '{"type":"Point","metric":"http_reqs","data":{"time":"%s","value":1}}\n' "$timestamp" > "$output"
        printf '{"type":"Point","metric":"http_req_duration","data":{"time":"%s","value":12}}\n' "$timestamp" >> "$output"
        printf '{"type":"Point","metric":"http_req_failed","data":{"time":"%s","value":0}}\n' "$timestamp" >> "$output"
        printf '{"type":"Point","metric":"vus","data":{"time":"%s","value":1}}\n' "$timestamp" >> "$output"
        """#
        try Data(fakeK6Source.utf8).write(to: fakeK6)
        try Data("export default function () {}".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeK6.path)

        let secret = "TEST_ONLY_COLLECTOR_VALUE"
        let configuration = LoadTestConfiguration(
            k6ExecutableURL: fakeK6,
            scriptURL: script,
            resultRootURL: root,
            targetRPS: [10],
            loadDurationSeconds: 1,
            baselineDurationSeconds: 1.05,
            cooldownDurationSeconds: 1.05,
            springMetrics: SpringMetricsConfiguration(
                endpointURL: URL(string: "http://fixture.local/actuator/prometheus")!,
                scrapeIntervalSeconds: 1,
                connectionTimeoutSeconds: 1,
                requestTimeoutSeconds: 1,
                required: true,
                saveRawScrapes: true,
                headers: [HTTPHeader(name: "Authorization", value: secret, isSecret: true)],
                primaryHikariPool: "primary",
                primaryServerURI: "/api/items"
            )
        )
        let orchestrator = LoadTestOrchestrator(metricsClient: SpringMetricsClient(
            protocolClasses: [PrometheusFixtureURLProtocol.self]
        ))

        let result = try await orchestrator.run(configuration: configuration)

        let step = try XCTUnwrap(result.steps.first)
        XCTAssertTrue(step.spring.springMetricsAvailable)
        XCTAssertGreaterThanOrEqual(step.spring.scrapeCount, 3)
        XCTAssertNotNil(step.spring.processCPUAveragePercent)
        XCTAssertNotNil(step.spring.hikari?.activeMaximum)
        XCTAssertFalse(result.integratedTimeSeriesByStep[step.stepID, default: []].isEmpty)
        let stepDirectory = root.appendingPathComponent(result.runID)
            .appendingPathComponent("steps/001_10rps")
        let springJSONL = try String(
            contentsOf: stepDirectory.appendingPathComponent("spring-metrics.jsonl"),
            encoding: .utf8
        )
        XCTAssertTrue(springJSONL.contains("<redacted>"))
        XCTAssertFalse(springJSONL.contains(secret))
        let html = try String(
            contentsOf: root.appendingPathComponent(result.runID).appendingPathComponent("report.html"),
            encoding: .utf8
        )
        XCTAssertFalse(html.contains(secret))
    }

    func testRequiredMetricsRejectNonFiniteValuesBeforeK6Launch() async throws {
        PrometheusFixtureURLProtocol.reset()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("required-metrics-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fakeK6 = root.appendingPathComponent("fake-k6.sh")
        let script = root.appendingPathComponent("fixture.js")
        let marker = root.appendingPathComponent("k6-started")
        let fakeK6Source = #"""
        #!/bin/sh
        /usr/bin/touch "$MARKER_PATH"
        summary=""
        output=""
        while [ "$#" -gt 0 ]; do
          case "$1" in
            --summary-export) summary="$2"; shift 2 ;;
            --out) output="${2#json=}"; shift 2 ;;
            *) shift ;;
          esac
        done
        timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
        printf '{}\n' > "$summary"
        printf '{"type":"Point","metric":"http_reqs","data":{"time":"%s","value":1}}\n' "$timestamp" > "$output"
        printf '{"type":"Point","metric":"http_req_duration","data":{"time":"%s","value":12}}\n' "$timestamp" >> "$output"
        printf '{"type":"Point","metric":"http_req_failed","data":{"time":"%s","value":0}}\n' "$timestamp" >> "$output"
        """#
        try Data(fakeK6Source.utf8).write(to: fakeK6)
        try Data("export default function () {}".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeK6.path)
        let configuration = LoadTestConfiguration(
            k6ExecutableURL: fakeK6,
            scriptURL: script,
            resultRootURL: root,
            targetRPS: [10],
            loadDurationSeconds: 1,
            baselineDurationSeconds: 0,
            cooldownDurationSeconds: 0,
            additionalEnvironment: ["MARKER_PATH": marker.path],
            springMetrics: SpringMetricsConfiguration(
                endpointURL: URL(string: "http://fixture.local/invalid")!,
                required: true
            )
        )
        let orchestrator = LoadTestOrchestrator(metricsClient: SpringMetricsClient(
            protocolClasses: [PrometheusFixtureURLProtocol.self]
        ))

        do {
            _ = try await orchestrator.run(configuration: configuration)
            XCTFail("Metrics Required 검증 실패 시 run이 성공하면 안 됩니다.")
        } catch LoadTestCoreError.metricsValidationFailed(let message) {
            XCTAssertTrue(message.contains("유효하지 않습니다"))
        } catch {
            XCTFail("예상하지 못한 오류: \(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))

        var optionalConfiguration = configuration
        optionalConfiguration.springMetrics.required = false
        let optionalResult = try await orchestrator.run(configuration: optionalConfiguration)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertEqual(optionalResult.steps.count, 1)
        XCTAssertNotNil(optionalResult.metricsNotice)
    }

    func testMetricsConfigurationRejectsOutOfRangeIntervalWithoutSilentlyClamping() async {
        let configuration = SpringMetricsConfiguration(
            endpointURL: URL(string: "http://fixture.local/actuator/prometheus")!,
            scrapeIntervalSeconds: 0.5
        )

        XCTAssertEqual(configuration.scrapeIntervalSeconds, 0.5)
        do {
            _ = try await LoadTestOrchestrator().testConnection(configuration)
            XCTFail("범위를 벗어난 scrape interval은 연결 전에 거부되어야 합니다.")
        } catch LoadTestCoreError.invalidConfiguration(let message) {
            XCTAssertTrue(message.contains("1초에서 10초"))
        } catch {
            XCTFail("예상하지 못한 오류: \(error)")
        }
    }

    func testMetricsConfigurationRejectsNonFiniteTimeoutBeforeConnecting() async {
        let configuration = SpringMetricsConfiguration(
            endpointURL: URL(string: "http://fixture.local/actuator/prometheus")!,
            connectionTimeoutSeconds: .infinity
        )

        do {
            _ = try await LoadTestOrchestrator().testConnection(configuration)
            XCTFail("유한하지 않은 timeout은 연결 전에 거부되어야 합니다.")
        } catch LoadTestCoreError.invalidConfiguration(let message) {
            XCTAssertTrue(message.contains("유한한 0초 초과"))
        } catch {
            XCTFail("예상하지 못한 오류: \(error)")
        }
    }

    func testDiscoveryMapsAvailableMetricsAndLeavesMissingMetricsNil() throws {
        let document = PrometheusTextParser().parse("""
        process_cpu_usage 0.5
        jvm_memory_used_bytes{area="heap",id="eden"} 100
        hikaricp_connections_active{pool="primary"} 1
        hikaricp_connections_active{pool="replica"} 2
        http_server_requests_seconds_count{uri="/api/items",method="GET",status="200"} 3
        """)
        let discovery = SpringMetricDiscoveryService().discover(in: document)

        XCTAssertEqual(discovery.metricName(for: .processCPU), "process_cpu_usage")
        XCTAssertEqual(discovery.metricName(for: .heapUsed), "jvm_memory_used_bytes")
        XCTAssertNil(discovery.metricName(for: .systemCPU))
        XCTAssertEqual(discovery.hikariPools, ["primary", "replica"])
        XCTAssertEqual(discovery.serverURIs, ["/api/items"])

        let snapshot = SpringMetricsNormalizer().normalize(document, discovery: discovery)
        assertApproximatelyEqual(snapshot.processCPUPercent, 50)
        XCTAssertNil(snapshot.systemCPUPercent)
        XCTAssertNil(snapshot.heapMaxBytes)
        XCTAssertNil(snapshot.tomcatBusyThreads)
        XCTAssertNil(snapshot.httpServerByURI["/api/missing"])
    }

    func testNormalizationConvertsCpuPercentageAndSumsHeapPools() throws {
        let document = PrometheusTextParser().parse("""
        process_cpu_usage 0.91
        system_cpu_usage 42
        jvm_memory_used_bytes{area="heap",id="eden"} 100
        jvm_memory_used_bytes{area="heap",id="old"} 50
        jvm_memory_used_bytes{area="nonheap",id="code"} 30
        jvm_memory_committed_bytes{area="heap",id="eden"} 150
        jvm_memory_committed_bytes{area="heap",id="old"} 100
        jvm_memory_max_bytes{area="heap",id="eden"} 200
        jvm_memory_max_bytes{area="heap",id="old"} -1
        """)
        let discovery = SpringMetricDiscoveryService().discover(in: document)
        let snapshot = SpringMetricsNormalizer().normalize(document, discovery: discovery)

        assertApproximatelyEqual(snapshot.processCPUPercent, 91)
        assertApproximatelyEqual(snapshot.systemCPUPercent, 42)
        assertApproximatelyEqual(snapshot.heapUsedBytes, 150)
        assertApproximatelyEqual(snapshot.heapCommittedBytes, 250)
        assertApproximatelyEqual(snapshot.heapMaxBytes, 200)
        assertApproximatelyEqual(snapshot.nonHeapUsedBytes, 30)
        // max가 음수인 old pool은 usage 계산의 분자와 분모에서 모두 제외한다.
        assertApproximatelyEqual(snapshot.heapUsagePercent, 50)
    }

    func testNormalizationKeepsMultipleHikariPoolsAndAggregatesHttpErrors() throws {
        let document = PrometheusTextParser().parse("""
        hikaricp_connections_active{pool="primary"} 3
        hikaricp_connections_active{pool="replica"} 1
        hikaricp_connections_max{pool="primary"} 4
        hikaricp_connections_max{pool="replica"} 8
        hikaricp_connections_pending{pool="primary"} 2
        hikaricp_connections_acquire_seconds_count{pool="primary"} 10
        hikaricp_connections_acquire_seconds_sum{pool="primary"} 1.5
        http_server_requests_seconds_count{uri="/api/items",method="GET",status="200",outcome="SUCCESS"} 10
        http_server_requests_seconds_count{uri="/api/items",method="GET",status="500",outcome="SERVER_ERROR"} 2
        http_server_requests_seconds_sum{uri="/api/items",method="GET",status="200",outcome="SUCCESS"} 4
        http_server_requests_seconds_max{uri="/api/items",method="GET",status="200",outcome="SUCCESS"} 0.8
        """)
        let discovery = SpringMetricDiscoveryService().discover(in: document)
        let snapshot = SpringMetricsNormalizer().normalize(document, discovery: discovery)

        XCTAssertEqual(Set(snapshot.hikariPools.keys), ["primary", "replica"])
        XCTAssertEqual(snapshot.hikariPools["primary"]?.active, 3)
        XCTAssertEqual(snapshot.hikariPools["replica"]?.maximum, 8)
        XCTAssertEqual(snapshot.httpServer.requestCount, 12)
        XCTAssertEqual(snapshot.httpServer.errorCount, 2)
        XCTAssertEqual(snapshot.httpServer.totalDurationSeconds, 4)
        XCTAssertEqual(snapshot.httpServer.maximumDurationSeconds, 0.8)
        XCTAssertEqual(snapshot.httpServerByURI["/api/items"]?.errorCount, 2)
    }

    func testAggregatorUsesLoadPhaseForGaugeStatisticsAndBaselineToCooldownForCounters() throws {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = [
            sample(at: base, elapsed: 0, phase: .baseline, snapshot: metric(
                processCPU: 10, heapUsed: 100, heapUsage: 20,
                gcCount: 10, gcSum: 1, promoted: 100, hikariActive: 2, hikariMaximum: 4,
                hikariPending: 0, acquireCount: 10, acquireSum: 1,
                requestCount: 100, errorCount: 2, requestSum: 10, requestMax: 0.2
            )),
            sample(at: base.addingTimeInterval(1), elapsed: 1, phase: .load, snapshot: metric(
                processCPU: 40, heapUsed: 100, heapUsage: 40,
                gcCount: 11, gcSum: 2, promoted: 120, hikariActive: 3, hikariMaximum: 4,
                hikariPending: 1, acquireCount: 12, acquireSum: 1.4,
                requestCount: 110, errorCount: 3, requestSum: 11, requestMax: 0.5
            )),
            sample(at: base.addingTimeInterval(2), elapsed: 2, phase: .load, snapshot: metric(
                processCPU: 60, heapUsed: 200, heapUsage: 60,
                gcCount: 13, gcSum: 4, promoted: 150, hikariActive: 4, hikariMaximum: 4,
                hikariPending: 2, acquireCount: 14, acquireSum: 2,
                requestCount: 130, errorCount: 5, requestSum: 14, requestMax: 0.7
            )),
            sample(at: base.addingTimeInterval(3), elapsed: 3, phase: .cooldown, snapshot: metric(
                processCPU: 90, heapUsed: 900, heapUsage: 90,
                gcCount: 15, gcSum: 5, promoted: 180, hikariActive: 2, hikariMaximum: 4,
                hikariPending: 0, acquireCount: 15, acquireSum: 2.5,
                requestCount: 140, errorCount: 6, requestSum: 15, requestMax: 0.9
            ))
        ]

        let summary = SpringMetricsAggregator().aggregate(samples: samples, loadDurationSeconds: 10)

        XCTAssertTrue(summary.springMetricsAvailable)
        assertApproximatelyEqual(summary.processCPUAveragePercent, 50)
        assertApproximatelyEqual(summary.processCPUMaximumPercent, 60)
        assertApproximatelyEqual(summary.heapUsedAverageBytes, 150)
        assertApproximatelyEqual(summary.heapUsedMaximumBytes, 200)
        assertApproximatelyEqual(summary.heapUsageAveragePercent, 50)
        assertApproximatelyEqual(summary.heapUsageMaximumPercent, 60)
        assertApproximatelyEqual(summary.gcPauseCountDelta, 5)
        assertApproximatelyEqual(summary.gcPauseTotalMilliseconds, 4_000)
        assertApproximatelyEqual(summary.gcOverheadPercent, 40)
        assertApproximatelyEqual(summary.promotedBytesDelta, 80)
        assertApproximatelyEqual(summary.promotedBytesPerSecond, 8)
        assertApproximatelyEqual(summary.serverRequestCountDelta, 40)
        assertApproximatelyEqual(summary.serverRequestRate, 4)
        assertApproximatelyEqual(summary.serverErrorCountDelta, 4)
        assertApproximatelyEqual(summary.serverErrorRatePercent, 10)
        assertApproximatelyEqual(summary.serverTotalDurationDeltaMilliseconds, 5_000)
        assertApproximatelyEqual(summary.serverAverageDurationMilliseconds, 125)
        assertApproximatelyEqual(summary.serverMaximumDurationMilliseconds, 700)
    }

    func testAggregatorSeparatesHikariPoolsAndSupportsPrimaryPoolSelection() {
        let base = Date(timeIntervalSince1970: 1_700_000_100)
        let samples = [
            sample(at: base, elapsed: 0, phase: .baseline, snapshot: metric(
                hikari: ["primary": hikari(active: 1, maximum: 4, creationCount: 10, creationSum: 1), "replica": hikari(active: 2, maximum: 8)]
            )),
            sample(at: base.addingTimeInterval(1), elapsed: 1, phase: .load, snapshot: metric(
                hikari: ["primary": hikari(active: 3, maximum: 4, pending: 1, creationCount: 11, creationSum: 1.2), "replica": hikari(active: 4, maximum: 8)]
            )),
            sample(at: base.addingTimeInterval(2), elapsed: 2, phase: .load, snapshot: metric(
                hikari: ["primary": hikari(active: 4, maximum: 4, pending: 2, creationCount: 13, creationSum: 1.5), "replica": hikari(active: 5, maximum: 8)]
            )),
            sample(at: base.addingTimeInterval(3), elapsed: 3, phase: .cooldown, snapshot: metric(
                hikari: ["primary": hikari(active: 2, maximum: 4, creationCount: 14, creationSum: 1.8), "replica": hikari(active: 3, maximum: 8)]
            ))
        ]

        let summary = SpringMetricsAggregator().aggregate(
            samples: samples,
            loadDurationSeconds: 10,
            primaryHikariPool: "primary"
        )

        XCTAssertEqual(Set(summary.hikariPools.keys), ["primary", "replica"])
        assertApproximatelyEqual(summary.hikari?.activeAverage, 3.5)
        assertApproximatelyEqual(summary.hikari?.maximumConnections, 4)
        assertApproximatelyEqual(summary.hikari?.utilizationMaximumPercent, 100)
        assertApproximatelyEqual(summary.hikari?.pendingMaximum, 2)
        XCTAssertEqual(summary.hikari?.pendingConsecutiveSamples, 2)
        assertApproximatelyEqual(summary.hikari?.creationCountDelta, 4)
        assertApproximatelyEqual(summary.hikari?.creationAverageMilliseconds, 200)
        assertApproximatelyEqual(summary.hikariPools["replica"]?.maximumConnections, 8)
        assertApproximatelyEqual(summary.hikariTotal?.activeMaximum, 9)
        assertApproximatelyEqual(summary.hikariTotal?.maximumConnections, 12)
    }

    func testAggregatorCarriesExtendedGaugeMetricsIntoSummary() {
        let base = Date(timeIntervalSince1970: 1_700_000_150)
        var first = SpringMetricSnapshot()
        first.processorCount = 8
        first.processUptimeSeconds = 100
        first.heapCommittedBytes = 800
        first.heapMaxBytes = 1_000
        first.nonHeapUsedBytes = 120
        first.tomcatCurrentThreads = 20
        first.tomcatMaxThreads = 200
        first.hikariPools = ["primary": hikari(active: 2, minimum: 3, maximum: 10)]
        var second = first
        second.processUptimeSeconds = 102
        second.heapCommittedBytes = 900
        second.nonHeapUsedBytes = 140
        second.tomcatCurrentThreads = 24

        let summary = SpringMetricsAggregator().aggregate(
            samples: [
                sample(at: base, elapsed: 0, phase: .baseline, snapshot: first),
                sample(at: base.addingTimeInterval(1), elapsed: 1, phase: .load, snapshot: first),
                sample(at: base.addingTimeInterval(2), elapsed: 2, phase: .load, snapshot: second),
                sample(at: base.addingTimeInterval(3), elapsed: 3, phase: .cooldown, snapshot: second)
            ],
            loadDurationSeconds: 2,
            primaryHikariPool: "primary"
        )

        assertApproximatelyEqual(summary.availableProcessorCountMaximum, 8)
        assertApproximatelyEqual(summary.processUptimeMaximumSeconds, 102)
        assertApproximatelyEqual(summary.heapCommittedAverageBytes, 850)
        assertApproximatelyEqual(summary.heapCommittedMaximumBytes, 900)
        assertApproximatelyEqual(summary.heapMaximumBytes, 1_000)
        assertApproximatelyEqual(summary.nonHeapUsedAverageBytes, 130)
        assertApproximatelyEqual(summary.nonHeapUsedMaximumBytes, 140)
        assertApproximatelyEqual(summary.tomcatCurrentAverage, 22)
        assertApproximatelyEqual(summary.tomcatCurrentMaximum, 24)
        assertApproximatelyEqual(summary.tomcatConfiguredMaximum, 200)
        assertApproximatelyEqual(summary.hikari?.minimumConnections, 3)
    }

    func testCounterResetIsNAToPreventFalseDelta() {
        let base = Date(timeIntervalSince1970: 1_700_000_200)
        let samples = [
            sample(at: base, elapsed: 0, phase: .baseline, snapshot: metric(gcCount: 10, gcSum: 4)),
            sample(at: base.addingTimeInterval(1), elapsed: 1, phase: .load, snapshot: metric(gcCount: 8, gcSum: 3)),
            sample(at: base.addingTimeInterval(2), elapsed: 2, phase: .cooldown, snapshot: metric(gcCount: 9, gcSum: 3.5))
        ]

        let summary = SpringMetricsAggregator().aggregate(samples: samples, loadDurationSeconds: 5)

        XCTAssertTrue(summary.counterResetDetected)
        XCTAssertNil(summary.gcPauseCountDelta)
        XCTAssertNil(summary.gcPauseTotalMilliseconds)
        XCTAssertTrue(summary.warnings.contains { $0.contains("counter reset") })
    }

    func testHistogramQuantileIsOnlyAvailableWhenBucketsExist() {
        let aggregator = SpringMetricsAggregator()
        let buckets = [
            HistogramBucket(upperBound: 0.1, cumulativeCount: 5),
            HistogramBucket(upperBound: 0.5, cumulativeCount: 10),
            HistogramBucket(upperBound: .infinity, cumulativeCount: 10)
        ]

        XCTAssertNotNil(aggregator.histogramQuantile(0.95, buckets: buckets))
        XCTAssertNil(aggregator.histogramQuantile(0.95, buckets: nil))
        XCTAssertNil(aggregator.histogramQuantile(0.95, buckets: []))
    }

    func testHistogramCounterResetProducesWarningAndNoPercentile() {
        let base = Date(timeIntervalSince1970: 1_700_000_250)
        var baseline = metric(processCPU: 10)
        baseline.gcPauseBuckets = [
            HistogramBucket(upperBound: 0.1, cumulativeCount: 10),
            HistogramBucket(upperBound: .infinity, cumulativeCount: 20)
        ]
        var load = metric(processCPU: 20)
        load.gcPauseBuckets = baseline.gcPauseBuckets
        var cooldown = metric(processCPU: 10)
        cooldown.gcPauseBuckets = [
            HistogramBucket(upperBound: 0.1, cumulativeCount: 2),
            HistogramBucket(upperBound: .infinity, cumulativeCount: 3)
        ]
        let samples = [
            sample(at: base, elapsed: 0, phase: .baseline, snapshot: baseline),
            sample(at: base.addingTimeInterval(1), elapsed: 1, phase: .load, snapshot: load),
            sample(at: base.addingTimeInterval(2), elapsed: 2, phase: .cooldown, snapshot: cooldown)
        ]

        let summary = SpringMetricsAggregator().aggregate(samples: samples, loadDurationSeconds: 1)

        XCTAssertTrue(summary.counterResetDetected)
        XCTAssertNil(summary.gcPauseP95Milliseconds)
        XCTAssertTrue(summary.warnings.contains { $0.contains("jvm_gc_pause_seconds_bucket") })
    }

    func testMissingScrapesRemainUnavailableAndAreCounted() {
        let failure = sample(
            at: Date(timeIntervalSince1970: 1_700_000_300),
            elapsed: 0,
            phase: .load,
            status: .transportError,
            snapshot: nil
        )

        let summary = SpringMetricsAggregator().aggregate(samples: [failure], loadDurationSeconds: 5)

        XCTAssertFalse(summary.springMetricsAvailable)
        XCTAssertEqual(summary.scrapeCount, 1)
        XCTAssertEqual(summary.scrapeFailureCount, 1)
        XCTAssertEqual(summary.scrapeFailureRatePercent, 100, accuracy: 0.000_001)
        XCTAssertNil(summary.processCPUMaximumPercent)
        XCTAssertTrue(summary.warnings.first?.contains("수집하지 못했습니다") == true)
    }

    func testPartialScrapeLowersAnalysisConfidenceWhileKeepingMetrics() {
        let partial = sample(
            at: Date(timeIntervalSince1970: 1_700_000_301),
            elapsed: 0,
            phase: .load,
            status: .partial,
            snapshot: metric(processCPU: 50)
        )

        let summary = SpringMetricsAggregator().aggregate(samples: [partial], loadDurationSeconds: 5)

        XCTAssertTrue(summary.springMetricsAvailable)
        XCTAssertEqual(summary.scrapeFailureCount, 1)
        XCTAssertEqual(summary.scrapeFailureRatePercent, 100, accuracy: 0.000_001)
        assertApproximatelyEqual(summary.processCPUMaximumPercent, 50)
    }

    func testPhaseControllerTransitionsBaselineLoadAndCooldown() async {
        let controller = MetricsPhaseController(.baseline)
        let baseline = await controller.current()
        XCTAssertEqual(baseline, .baseline)
        await controller.set(.load)
        let load = await controller.current()
        XCTAssertEqual(load, .load)
        await controller.set(.cooldown)
        let cooldown = await controller.current()
        XCTAssertEqual(cooldown, .cooldown)
    }

    func testTimeSeriesAlignmentUsesLocalTimeAndComputesIntervalValues() throws {
        let base = Date(timeIntervalSince1970: 1_700_000_400)
        let samples = [
            sample(at: base, elapsed: 0, phase: .baseline, snapshot: metric(
                gcSum: 1, requestCount: 0, hikari: ["primary": hikari(active: 1, maximum: 4, acquireCount: 10, acquireSum: 1)]
            )),
            sample(at: base.addingTimeInterval(1), elapsed: 1, phase: .load, snapshot: metric(
                processCPU: 50, gcSum: 1.1, requestCount: 10, hikari: ["primary": hikari(active: 2, maximum: 4, acquireCount: 12, acquireSum: 1.4)]
            )),
            sample(at: base.addingTimeInterval(2), elapsed: 2, phase: .load, snapshot: metric(
                processCPU: 60, gcSum: 1.35, requestCount: 20, hikari: ["primary": hikari(active: 3, maximum: 4, acquireCount: 14, acquireSum: 1.8)]
            ))
        ]
        let k6 = [
            K6TimeSeriesPoint(timestamp: base.addingTimeInterval(1.1), elapsedSeconds: 1.1, actualRPS: 100, p95Milliseconds: 80, p99Milliseconds: 120, activeVUs: 4),
            K6TimeSeriesPoint(timestamp: base.addingTimeInterval(2.1), elapsedSeconds: 2.1, actualRPS: 110, p95Milliseconds: 100, p99Milliseconds: 180, activeVUs: 5)
        ]

        let aligned = TimeSeriesAligner().align(springSamples: samples, k6Points: k6, primaryHikariPool: "primary")

        XCTAssertEqual(aligned.count, 3)
        assertApproximatelyEqual(aligned[1].actualRPS, 100)
        assertApproximatelyEqual(aligned[1].p95Milliseconds, 80)
        assertApproximatelyEqual(aligned[2].p99Milliseconds, 180)
        assertApproximatelyEqual(aligned[2].gcPauseMilliseconds, 250)
        assertApproximatelyEqual(aligned[2].hikariAcquireMilliseconds, 200)
        assertApproximatelyEqual(aligned[2].hikariUtilizationPercent, 75)
        assertApproximatelyEqual(aligned[2].serverRequestRate, 10)
        XCTAssertEqual(aligned[2].elapsedSeconds, 2, accuracy: 0.000_001)
    }

    func testTimeSeriesAlignmentOrdersSamplesByMonotonicElapsedTime() {
        let base = Date(timeIntervalSince1970: 1_700_000_500)
        let samples = [
            sample(at: base, elapsed: 2, phase: .load, snapshot: metric(processCPU: 20)),
            sample(at: base.addingTimeInterval(100), elapsed: 1, phase: .load, snapshot: metric(processCPU: 10))
        ]

        let aligned = TimeSeriesAligner().align(springSamples: samples, k6Points: [])

        XCTAssertEqual(aligned.map(\.elapsedSeconds), [1, 2])
        XCTAssertEqual(aligned.map(\.processCPUPercent), [10, 20])
    }

    func testTimeSeriesAlignmentDoesNotFallbackWhenPrimaryServerURIIsMissing() {
        let base = Date(timeIntervalSince1970: 1_700_000_600)
        let samples = [
            sample(at: base, elapsed: 0, phase: .load, snapshot: metric(requestCount: 10)),
            sample(at: base.addingTimeInterval(1), elapsed: 1, phase: .load, snapshot: metric(requestCount: 20))
        ]

        let aligned = TimeSeriesAligner().align(
            springSamples: samples,
            k6Points: [],
            primaryServerURI: "/api/missing"
        )

        XCTAssertNil(aligned.last?.serverRequestRate)
    }

    func testSpringAndK6ResultsRemainCombinedByStep() {
        let k6 = K6StepSummary(
            targetRPS: 100,
            actualRPS: 98,
            p50Milliseconds: 20,
            p95Milliseconds: 80,
            p99Milliseconds: 120,
            errorRatePercent: 0,
            activeVUsMaximum: 20,
            droppedIterations: 1,
            durationSeconds: 10,
            timeSeries: []
        )
        var spring = SpringStepSummary()
        spring.springMetricsAvailable = true
        spring.processCPUMaximumPercent = 70
        let combined = CombinedStepResult(stepIndex: 1, stepID: "001_100rps", k6: k6, spring: spring)

        XCTAssertEqual(combined.id, "001_100rps")
        XCTAssertEqual(combined.k6.targetRPS, 100)
        XCTAssertEqual(combined.k6.p95Milliseconds, 80)
        XCTAssertEqual(combined.spring.processCPUMaximumPercent, 70)
    }

    func testAnalyzerEmitsCpuCandidateWithNumericEvidence() {
        let previous = combined(stepID: "001_100rps", p95: 100, p99: 120, spring: availableSpring(cpuMax: 60))
        let current = combined(stepID: "002_150rps", p95: 147, p99: 180, spring: availableSpring(cpuMax: 91.2))

        let findings = BottleneckAnalyzer().analyze([previous, current], thresholds: .init())[1].findings
        let cpu = findings.first { $0.rule == "APPLICATION_CPU_SATURATION_CANDIDATE" }

        XCTAssertNotNil(cpu)
        XCTAssertTrue(cpu?.message.contains("91.2%") == true)
        XCTAssertTrue(cpu?.message.contains("47.0%") == true)
        XCTAssertTrue(cpu?.message.contains("가능성") == true)
        XCTAssertTrue(cpu?.evidence.contains("process_cpu_max=91.2%") == true)
    }

    func testAnalyzerUsesAverageCpuEvidenceWhenAverageThresholdTriggers() {
        let previous = combined(stepID: "001_100rps", p95: 100, p99: 120, spring: availableSpring(cpuMax: 70))
        var spring = availableSpring(cpuMax: 80)
        spring.processCPUAveragePercent = 78
        let current = combined(stepID: "002_150rps", p95: 140, p99: 180, spring: spring)

        let findings = BottleneckAnalyzer().analyze([previous, current], thresholds: .init())[1].findings
        let cpu = findings.first { $0.rule == "APPLICATION_CPU_SATURATION_CANDIDATE" }

        XCTAssertTrue(cpu?.message.contains("평균 78.0%") == true)
        XCTAssertTrue(cpu?.evidence.contains("process_cpu_avg=78.0%") == true)
    }

    func testAnalyzerEmitsHikariCandidateWithoutClaimingDefinitiveCause() {
        var hikari = HikariPoolSummary()
        hikari.activeMaximum = 10
        hikari.maximumConnections = 10
        hikari.utilizationMaximumPercent = 100
        hikari.pendingMaximum = 24
        hikari.pendingConsecutiveSamples = 2

        let previous = combined(stepID: "001_100rps", p95: 100, p99: 120, spring: availableSpring(hikari: hikari))
        let current = combined(stepID: "002_150rps", p95: 150, p99: 190, spring: availableSpring(hikari: hikari))
        let findings = BottleneckAnalyzer().analyze([previous, current], thresholds: .init())[1].findings
        let hikariFinding = findings.first { $0.rule == "HIKARI_SATURATION_CANDIDATE" }

        XCTAssertNotNil(hikariFinding)
        XCTAssertTrue(hikariFinding?.message.contains("100.0%") == true)
        XCTAssertTrue(hikariFinding?.message.contains("24.0개") == true)
        XCTAssertTrue(hikariFinding?.message.contains("추가 확인이 필요합니다") == true)
        XCTAssertFalse(hikariFinding?.message.contains("확실히") == true)
    }

    func testAnalyzerEmitsGcPressureCandidateAndScrapeFailureWarning() {
        var previousSpring = availableSpring()
        previousSpring.gcPauseTotalMilliseconds = 100
        previousSpring.heapUsageMaximumPercent = 70
        previousSpring.gcOverheadPercent = 2

        var currentSpring = availableSpring()
        currentSpring.gcPauseTotalMilliseconds = 250
        currentSpring.heapUsageMaximumPercent = 85
        currentSpring.gcOverheadPercent = 10
        currentSpring.scrapeCount = 90
        currentSpring.scrapeFailureCount = 23
        currentSpring.scrapeFailureRatePercent = 23.0 / 90.0 * 100

        let previous = combined(stepID: "001_100rps", p95: 100, p99: 110, spring: previousSpring)
        let current = combined(stepID: "002_150rps", p95: 120, p99: 210, spring: currentSpring)
        let findings = BottleneckAnalyzer().analyze([previous, current], thresholds: .init())[1].findings

        let gc = findings.first { $0.rule == "GC_PRESSURE_CANDIDATE" }
        let scrape = findings.first { $0.rule == "SCRAPE_FAILURE_RATE" }
        XCTAssertNotNil(gc)
        XCTAssertTrue(gc?.message.contains("p99 Tail Latency") == true)
        XCTAssertNotNil(scrape)
        XCTAssertTrue(scrape?.message.contains("전체 90회 중 23회") == true)
    }

    func testAnalyzerDoesNotClaimNoSaturationWhenScrapeReliabilityIsDegraded() {
        var headroom = SpringStepSummary()
        headroom.springMetricsAvailable = true
        headroom.processCPUAveragePercent = 20
        headroom.gcOverheadPercent = 0.5
        headroom.tomcatThreadUtilizationMaximumPercent = 15
        var hikari = HikariPoolSummary()
        hikari.pendingMaximum = 0
        headroom.hikari = hikari

        let previous = combined(stepID: "001_100rps", p95: 100, p99: 120, spring: headroom)
        headroom.scrapeCount = 10
        headroom.scrapeFailureCount = 3
        headroom.scrapeFailureRatePercent = 30
        let current = combined(stepID: "002_150rps", p95: 150, p99: 170, spring: headroom)

        let findings = BottleneckAnalyzer().analyze([previous, current], thresholds: .init())[1].findings

        XCTAssertTrue(findings.contains { $0.rule == "SCRAPE_FAILURE_RATE" })
        XCTAssertFalse(findings.contains { $0.rule == "NO_VISIBLE_SPRING_SATURATION" })
    }

    func testAnalyzerReportsUnavailableMetrics() {
        let step = combined(stepID: "001_100rps", p95: 100, p99: 120, spring: SpringStepSummary())
        let findings = BottleneckAnalyzer().analyze([step], thresholds: .init()).first?.findings ?? []

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.rule, "METRICS_UNAVAILABLE")
        XCTAssertTrue(findings.first?.message.contains("k6 결과 보고서는 정상 생성") == true)
    }

    func testSecretRedactorAndReportsDoNotExposeSecretHeader() throws {
        let secret = "TEST_ONLY_REPORT_VALUE"
        let headers = [
            HTTPHeader(name: "Authorization", value: secret, isSecret: true),
            HTTPHeader(name: "X-Trace", value: "trace-value", isSecret: false),
            HTTPHeader(name: "X-Markdown", value: "trace|value\n<script>`", isSecret: false)
        ]
        let redactor = SecretRedactor(headers: headers)

        XCTAssertEqual(redactor.redact("Authorization: \(secret)"), "Authorization: <redacted>")
        XCTAssertEqual(redactor.sanitizedHeaders(headers)["Authorization"], "<redacted>")
        XCTAssertEqual(redactor.sanitizedHeaders(headers)["X-Trace"], "trace-value")
        XCTAssertEqual(redactor.sanitizedHeaders([
            HTTPHeader(name: "X-Duplicate", value: "first", isSecret: false),
            HTTPHeader(name: "X-Duplicate", value: "last", isSecret: false)
        ])["X-Duplicate"], "last")

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("load-test-report-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var spring = SpringStepSummary()
        spring.warnings = ["counter reset 경고"]
        var reportHikari = HikariPoolSummary()
        reportHikari.creationCountDelta = 2
        spring.hikari = reportHikari
        let k6 = K6StepSummary(
            targetRPS: 100,
            actualRPS: 100,
            p50Milliseconds: 10,
            p95Milliseconds: 20,
            p99Milliseconds: 30,
            errorRatePercent: 0,
            activeVUsMaximum: 4,
            droppedIterations: 0,
            durationSeconds: 1,
            timeSeries: []
        )
        let result = LoadTestRunResult(
            runID: "run-secret-check",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            finishedAt: Date(timeIntervalSince1970: 1_700_000_001),
            steps: [CombinedStepResult(stepIndex: 1, stepID: "001_100rps", k6: k6, spring: spring)],
            metricsNotice: nil
        )
        let configuration = LoadTestConfiguration(
            k6ExecutableURL: URL(fileURLWithPath: "/usr/bin/false"),
            scriptURL: URL(fileURLWithPath: "/tmp/test.js"),
            resultRootURL: root,
            targetRPS: [100],
            loadDurationSeconds: 1,
            baselineDurationSeconds: 0,
            cooldownDurationSeconds: 0,
            springMetrics: SpringMetricsConfiguration(
                endpointURL: URL(string: "http://127.0.0.1:9292/actuator/prometheus")!,
                headers: headers,
                primaryHikariPool: "primary",
                primaryServerURI: "/api/items"
            )
        )

        try ReportGenerator().generateRunReport(
            result: result,
            integratedTimeSeries: [:],
            configuration: configuration,
            runDirectory: root
        )

        for path in [
            root.appendingPathComponent("manifest.json"),
            root.appendingPathComponent("comparison.csv"),
            root.appendingPathComponent("report.html"),
            root.appendingPathComponent("report.md")
        ] {
            let content = try String(contentsOf: path, encoding: .utf8)
            XCTAssertFalse(content.contains(secret), "secret leaked in \(path.lastPathComponent)")
        }
        let manifest = try String(contentsOf: root.appendingPathComponent("manifest.json"), encoding: .utf8)
        XCTAssertTrue(manifest.contains("<redacted>"))
        XCTAssertTrue(manifest.contains("\"schemaVersion\" : 2"))
        XCTAssertTrue(manifest.contains("test.js"))
        XCTAssertFalse(manifest.contains("/tmp/test.js"))
        XCTAssertTrue(manifest.contains("primaryHikariPool"))
        XCTAssertTrue(manifest.contains("/api/items"))
        let runResultData = try Data(contentsOf: root.appendingPathComponent("run-result.json"))
        let resultDecoder = JSONDecoder()
        resultDecoder.dateDecodingStrategy = .iso8601
        resultDecoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "+Inf",
            negativeInfinity: "-Inf",
            nan: "NaN"
        )
        XCTAssertEqual(try resultDecoder.decode(LoadTestRunResult.self, from: runResultData), result)
        let recordData = try Data(contentsOf: root.appendingPathComponent("run-record.json"))
        let record = try resultDecoder.decode(LoadTestRunRecord.self, from: recordData)
        XCTAssertEqual(record, LoadTestRunRecord(result: result))
        XCTAssertEqual(record.schemaVersion, 1)
        XCTAssertEqual(record.targetRPS, [100])
        XCTAssertEqual(record.maxActualRPS, 100)
        XCTAssertEqual(record.maxP95Milliseconds, 20)
        XCTAssertEqual(record.maxP99Milliseconds, 30)
        XCTAssertEqual(record.maxErrorRatePercent, 0)
        XCTAssertFalse(record.springMetricsAvailable)
        XCTAssertTrue(record.requiresReview)
        let csv = try String(contentsOf: root.appendingPathComponent("comparison.csv"), encoding: .utf8)
        XCTAssertTrue(csv.contains("process_cpu_avg_percent"))
        XCTAssertTrue(csv.contains("spring_scrape_failure_count"))
        let markdown = try String(contentsOf: root.appendingPathComponent("report.md"), encoding: .utf8)
        XCTAssertTrue(markdown.contains("# Spring + k6 Load Test Report"))
        XCTAssertTrue(markdown.contains("## 테스트 설정"))
        XCTAssertTrue(markdown.contains("Active VUs"))
        XCTAssertTrue(markdown.contains("Available Processor Count"))
        XCTAssertTrue(markdown.contains("Heap Committed Maximum"))
        XCTAssertTrue(markdown.contains("Tomcat Configured Maximum"))
        XCTAssertTrue(markdown.contains("Promoted Rate"))
        XCTAssertTrue(markdown.contains("Server Total Duration Delta"))
        XCTAssertTrue(markdown.contains("Creation Count Delta"))
        XCTAssertTrue(markdown.contains("| REVIEW |"))
        XCTAssertTrue(markdown.contains("trace\\|value &lt;script&gt;&#96;"))
        XCTAssertFalse(markdown.contains("<script>"))
        XCTAssertTrue(markdown.contains("![실제 RPS와 p95/p99 지연 시간](charts/capacity-latency.png)"))
        XCTAssertEqual(markdown.components(separatedBy: "![").count - 1, 16)
        XCTAssertFalse(markdown.contains(secret))
        let html = try String(contentsOf: root.appendingPathComponent("report.html"), encoding: .utf8)
        XCTAssertTrue(html.contains("MySQL 서버 내부 상태와 개별 SQL 병목은 포함하지 않습니다"))
        XCTAssertTrue(html.contains("counter reset 경고"))
        XCTAssertEqual(html.components(separatedBy: "class=\"chart-info\"").count - 1, 16)
        XCTAssertTrue(html.contains("aria-label=\"실제 RPS와 p95/p99 지연 시간 설명\""))
        XCTAssertTrue(html.contains("class=\"timeline-chart\""))
        XCTAssertTrue(html.contains("p95/p99 응답 시간과 Active connection / Configured Max 비율"))
        XCTAssertFalse(html.contains("N/A%"))
        XCTAssertFalse(html.contains("N/A ms"))
        let chartNames = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("charts").path)
        XCTAssertEqual(chartNames.filter { $0.hasSuffix(".png") }.count, 16)
        let png = try Data(contentsOf: root.appendingPathComponent("charts/capacity-latency.png"))
        XCTAssertEqual(Array(png.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
    }

    func testSecretRedactorReplacesOverlappingSecretsLongestFirstAndIgnoresEmptyDuplicates() {
        let redactor = SecretRedactor(headers: [
            HTTPHeader(name: "X-Short", value: "abc", isSecret: true),
            HTTPHeader(name: "X-Long", value: "abcdef", isSecret: true),
            HTTPHeader(name: "X-Long-Duplicate", value: "abcdef", isSecret: true),
            HTTPHeader(name: "X-Empty", value: "", isSecret: true)
        ])

        XCTAssertEqual(
            redactor.redact("values: abcdef abc abcdef"),
            "values: <redacted> <redacted> <redacted>"
        )
        XCTAssertEqual(redactor.redact("plain text"), "plain text")
    }

    private func metric(
        processCPU: Double? = nil,
        systemCPU: Double? = nil,
        heapUsed: Double? = nil,
        heapUsage: Double? = nil,
        gcCount: Double? = nil,
        gcSum: Double? = nil,
        gcMax: Double? = nil,
        promoted: Double? = nil,
        hikariActive: Double? = nil,
        hikariMaximum: Double? = nil,
        hikariPending: Double? = nil,
        acquireCount: Double? = nil,
        acquireSum: Double? = nil,
        requestCount: Double? = nil,
        errorCount: Double? = nil,
        requestSum: Double? = nil,
        requestMax: Double? = nil,
        hikari: [String: HikariPoolSnapshot]? = nil
    ) -> SpringMetricSnapshot {
        var snapshot = SpringMetricSnapshot()
        snapshot.processCPUPercent = processCPU
        snapshot.systemCPUPercent = systemCPU
        snapshot.heapUsedBytes = heapUsed
        snapshot.heapUsagePercent = heapUsage
        snapshot.gcPauseCount = gcCount
        snapshot.gcPauseTotalSeconds = gcSum
        snapshot.gcPauseMaxSeconds = gcMax
        snapshot.promotedBytesTotal = promoted
        snapshot.hikariPools = hikari ?? (hikariActive != nil || hikariMaximum != nil || hikariPending != nil || acquireCount != nil || acquireSum != nil
            ? ["primary": self.hikari(active: hikariActive, maximum: hikariMaximum, pending: hikariPending, acquireCount: acquireCount, acquireSum: acquireSum)]
            : [:])
        snapshot.httpServer = HTTPServerSnapshot(
            requestCount: requestCount,
            errorCount: errorCount,
            totalDurationSeconds: requestSum,
            maximumDurationSeconds: requestMax
        )
        return snapshot
    }

    private func hikari(
        active: Double? = nil,
        minimum: Double? = nil,
        maximum: Double? = nil,
        pending: Double? = nil,
        acquireCount: Double? = nil,
        acquireSum: Double? = nil,
        creationCount: Double? = nil,
        creationSum: Double? = nil
    ) -> HikariPoolSnapshot {
        var snapshot = HikariPoolSnapshot()
        snapshot.active = active
        snapshot.minimum = minimum
        snapshot.maximum = maximum
        snapshot.pending = pending
        snapshot.acquireCount = acquireCount
        snapshot.acquireTotalSeconds = acquireSum
        snapshot.creationCount = creationCount
        snapshot.creationTotalSeconds = creationSum
        return snapshot
    }

    private func sample(
        at date: Date,
        elapsed: Double,
        phase: MetricsPhase,
        status: ScrapeParseStatus = .success,
        snapshot: SpringMetricSnapshot?
    ) -> SpringScrapeSample {
        SpringScrapeSample(
            localTimestamp: date,
            monotonicElapsedTime: elapsed,
            testRunID: "run-test",
            stepID: "001_100rps",
            targetRPS: 100,
            phase: phase,
            scrapeDuration: 0.01,
            httpStatus: status == .success ? 200 : nil,
            parseStatus: status,
            parseWarningCount: status == .success ? 0 : 1,
            metricValues: snapshot,
            rawPrometheusScrape: nil
        )
    }

    private func availableSpring(
        cpuMax: Double? = nil,
        hikari: HikariPoolSummary? = nil
    ) -> SpringStepSummary {
        var summary = SpringStepSummary()
        summary.springMetricsAvailable = true
        summary.processCPUMaximumPercent = cpuMax
        summary.hikari = hikari
        return summary
    }

    private func combined(
        stepID: String,
        p95: Double,
        p99: Double,
        spring: SpringStepSummary
    ) -> CombinedStepResult {
        let k6 = K6StepSummary(
            targetRPS: stepID.hasPrefix("001") ? 100 : 150,
            actualRPS: stepID.hasPrefix("001") ? 100 : 150,
            p50Milliseconds: p95 / 2,
            p95Milliseconds: p95,
            p99Milliseconds: p99,
            errorRatePercent: 0,
            activeVUsMaximum: 10,
            droppedIterations: 0,
            durationSeconds: 10,
            timeSeries: []
        )
        return CombinedStepResult(
            stepIndex: stepID.hasPrefix("001") ? 1 : 2,
            stepID: stepID,
            k6: k6,
            spring: spring
        )
    }

    private func assertApproximatelyEqual(
        _ actual: Double?,
        _ expected: Double,
        accuracy: Double = 0.000_001,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let actual else {
            XCTFail("expected \(expected), got nil", file: file, line: line)
            return
        }
        XCTAssertEqual(actual, expected, accuracy: accuracy, file: file, line: line)
    }

    private func imageContainsDominantColor(at url: URL, channel: Int) throws -> Bool {
        let data = try Data(contentsOf: url)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        for x in stride(from: 112, to: min(bitmap.pixelsWide, 1_147), by: 2) {
            for y in stride(from: 108, to: min(bitmap.pixelsHigh, 580), by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let values = [color.redComponent, color.greenComponent, color.blueComponent]
                let others = values.enumerated().filter { $0.offset != channel }.map(\.element)
                if values[channel] > 0.45, others.allSatisfy({ values[channel] > $0 + 0.12 }) {
                    return true
                }
            }
        }
        return false
    }

    private func fixture(_ name: String, extension fileExtension: String) throws -> String {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: fileExtension, subdirectory: "Fixtures")
        )
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func k6Line(metric: String, time: String, value: Double) -> String {
        "{\"type\":\"Point\",\"metric\":\"\(metric)\",\"data\":{\"time\":\"\(time)\",\"value\":\(value)}}"
    }
}

private final class PrometheusFixtureURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var scrapeCount = 0

    static func reset() {
        lock.lock()
        scrapeCount = 0
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "fixture.local"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.scrapeCount += 1
        let count = Self.scrapeCount
        Self.lock.unlock()

        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/plain; version=0.0.4"]
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let secret = request.value(forHTTPHeaderField: "Authorization") ?? ""
        let body: String
        if request.url?.path.contains("invalid") == true {
            body = """
            # Authorization \(secret)
            process_cpu_usage NaN
            jvm_memory_used_bytes{area="heap",id="old"} +Inf
            """
        } else {
            body = """
        # Authorization \(secret)
        process_cpu_usage 0.4
        system_cpu_usage 0.5
        jvm_memory_used_bytes{area="heap",id="old"} 400
        jvm_memory_max_bytes{area="heap",id="old"} 1000
        jvm_gc_pause_seconds_count \(count)
        jvm_gc_pause_seconds_sum \(Double(count) * 0.01)
        jvm_gc_pause_seconds_max 0.01
        jvm_threads_live_threads 20
        jvm_threads_peak_threads 25
        tomcat_threads_busy_threads{name="http-nio-8080"} 4
        tomcat_threads_config_max_threads{name="http-nio-8080"} 200
        hikaricp_connections_active{pool="primary"} 3
        hikaricp_connections_idle{pool="primary"} 7
        hikaricp_connections_max{pool="primary"} 10
        hikaricp_connections_pending{pool="primary"} 0
        hikaricp_connections_timeout_total{pool="primary"} 0
        hikaricp_connections_acquire_seconds_count{pool="primary"} \(count * 10)
        hikaricp_connections_acquire_seconds_sum{pool="primary"} \(Double(count) * 0.1)
        hikaricp_connections_acquire_seconds_max{pool="primary"} 0.02
        hikaricp_connections_usage_seconds_count{pool="primary"} \(count * 10)
        hikaricp_connections_usage_seconds_sum{pool="primary"} \(Double(count) * 0.5)
        hikaricp_connections_usage_seconds_max{pool="primary"} 0.08
        http_server_requests_seconds_count{method="GET",status="200",outcome="SUCCESS",uri="/api/items"} \(count * 100)
        http_server_requests_seconds_sum{method="GET",status="200",outcome="SUCCESS",uri="/api/items"} \(Double(count) * 2)
        http_server_requests_seconds_max{method="GET",status="200",outcome="SUCCESS",uri="/api/items"} 0.04
        """
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
