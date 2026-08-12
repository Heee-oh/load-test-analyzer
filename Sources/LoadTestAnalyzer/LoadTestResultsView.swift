import AppKit
import Charts
import Foundation
import LoadTestCore
import SwiftUI

struct LoadTestResultsView: View {
    let result: LoadTestRunResult?
    let resultDirectoryURL: URL?
    let onCreateNewTest: () -> Void

    @State private var selectedSection: DashboardSection = .overview

    enum DashboardSection: String, CaseIterable, Identifiable {
        case overview
        case capacity
        case timeline
        case diagnostics

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "요약"
            case .capacity: return "용량"
            case .timeline: return "타임라인"
            case .diagnostics: return "진단"
            }
        }

        var koreanTitle: String {
            switch self {
            case .overview: return "요약"
            case .capacity: return "용량"
            case .timeline: return "타임라인"
            case .diagnostics: return "진단"
            }
        }

        var icon: String {
            switch self {
            case .overview: return "sparkles"
            case .capacity: return "chart.xyaxis.line"
            case .timeline: return "waveform.path.ecg"
            case .diagnostics: return "stethoscope"
            }
        }
    }

    init(
        result: LoadTestRunResult?,
        resultDirectoryURL: URL? = nil,
        onCreateNewTest: @escaping () -> Void = {}
    ) {
        self.result = result
        self.resultDirectoryURL = resultDirectoryURL
        self.onCreateNewTest = onCreateNewTest
    }

    var body: some View {
        Group {
            if let result {
                resultContent(result)
            } else {
                emptyState
            }
        }
        .background(LTATheme.pageGradient)
        .onChange(of: result?.runID) { _, _ in
            selectedSection = .overview
        }
    }

    @ViewBuilder
    private func resultContent(_ result: LoadTestRunResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                summaryHeader(result)
                dashboardNavigation()

                switch selectedSection {
                case .overview:
                    overview(result)
                case .capacity:
                    capacityDashboard(result)
                case .timeline:
                    timelineDashboard(result)
                case .diagnostics:
                    diagnosticsDashboard(result)
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: 1_560)
            .frame(maxWidth: .infinity)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 22) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(LTATheme.accent)
                .frame(width: 76, height: 76)
                .background(LTATheme.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

            VStack(spacing: 7) {
                Text("아직 분석 결과가 없습니다")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(LTATheme.textPrimary)
                Text("k6 시나리오와 Spring Boot 메트릭을 설정하고 첫 부하 테스트를 실행해 보세요.")
                    .font(.callout)
                    .foregroundStyle(LTATheme.textSecondary)
                    .multilineTextAlignment(.center)
            }

            Button(action: onCreateNewTest) {
                Label("새 테스트 만들기", systemImage: "plus")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .keyboardShortcut(.return, modifiers: [.command])
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
        .accessibilityElement(children: .contain)
    }

    private func summaryHeader(_ result: LoadTestRunResult) -> some View {
        let status = overallStatus(result)
        let scrape = scrapeReliability(result)
        return VStack(alignment: .leading, spacing: 18) {
            AppCard(elevated: true) {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                AppBadge(text: status.title, tone: status.tone, icon: status.icon)
                                Text("통합 부하 테스트 결과")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LTATheme.textSecondary)
                            }
                            Text("성능 상태를 한눈에 확인하세요")
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .foregroundStyle(LTATheme.textPrimary)
                            Text("Run \(result.runID)")
                                .font(.caption.monospaced())
                                .foregroundStyle(LTATheme.textSecondary)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 12)
                        VStack(alignment: .trailing, spacing: 5) {
                            Text(result.startedAt, format: .dateTime.year().month().day().hour().minute())
                                .font(.callout.weight(.medium))
                                .foregroundStyle(LTATheme.textPrimary)
                            Text("완료 · \(result.finishedAt, format: .dateTime.hour().minute().second())")
                                .font(.caption)
                                .foregroundStyle(LTATheme.textSecondary)
                            Text("\(result.steps.count)개 RPS 단계 · \(formatted(result.finishedAt.timeIntervalSince(result.startedAt), digits: 0, suffix: "초"))")
                                .font(.caption)
                                .foregroundStyle(LTATheme.textSecondary)
                        }
                    }

                    Divider().overlay(LTATheme.border)

                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                        spacing: 12
                    ) {
                        AppMetricCard(title: "Actual RPS 최대", value: formatted(maxActualRPS(result.steps)), detail: "k6", icon: "gauge.with.dots.needle.bottom.50percent", tint: LTATheme.actualRPS)
                        AppMetricCard(title: "p95 최대", value: formatted(maxP95(result.steps), suffix: " ms"), detail: "Latency", icon: "clock", tint: LTATheme.p95)
                        AppMetricCard(title: "p99 최대", value: formatted(maxP99(result.steps), suffix: " ms"), detail: "Tail", icon: "waveform.path.ecg", tint: LTATheme.p99)
                        AppMetricCard(title: "오류율 최대", value: formatted(maxErrorRate(result.steps), suffix: "%"), detail: "k6", icon: "xmark.octagon", tint: LTATheme.critical)
                        AppMetricCard(title: "Process CPU 최대", value: formatted(maxProcessCPU(result.steps), suffix: "%"), detail: "Spring", icon: "cpu", tint: LTATheme.processCPU)
                        AppMetricCard(title: "Heap 사용률 최대", value: formatted(maxHeapUsage(result.steps), suffix: "%"), detail: "JVM", icon: "memorychip", tint: LTATheme.heap)
                        AppMetricCard(title: "Scrape 신뢰도", value: scrape.value, detail: scrape.detail, icon: "antenna.radiowaves.left.and.right", tint: scrape.tone.color)
                    }

                    HStack(alignment: .top, spacing: 12) {
                        if let notice = result.metricsNotice {
                            Label(notice, systemImage: "info.circle.fill")
                                .font(.callout)
                                .foregroundStyle(LTATheme.warningForeground)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        reportActions
                    }
                }
            }
        }
    }

    private var reportActions: some View {
        Group {
            if let resultDirectoryURL {
                let safeDirectoryURL = regularDirectoryURL(resultDirectoryURL)
                let htmlURL = safeDirectoryURL.flatMap { regularFileURL(named: "report.html", in: $0) }
                let markdownURL = safeDirectoryURL.flatMap { regularFileURL(named: "report.md", in: $0) }
                HStack(spacing: 8) {
                    Button {
                        if let htmlURL { NSWorkspace.shared.open(htmlURL) }
                    } label: {
                        Label("HTML", systemImage: "doc.text")
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(htmlURL == nil)

                    Button {
                        if let markdownURL { NSWorkspace.shared.open(markdownURL) }
                    } label: {
                        Label("Markdown", systemImage: "doc.plaintext")
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(markdownURL == nil)

                    Button {
                        if let safeDirectoryURL { NSWorkspace.shared.open(safeDirectoryURL) }
                    } label: {
                        Label("결과 폴더", systemImage: "folder")
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(safeDirectoryURL == nil)
                }
            }
        }
    }

    private func dashboardNavigation() -> some View {
        AppCard(padding: 10) {
            Picker("결과 섹션", selection: $selectedSection) {
                ForEach(DashboardSection.allCases) { section in
                    Label(section.koreanTitle, systemImage: section.icon)
                        .tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("결과 섹션")
        }
    }

    private func overview(_ result: LoadTestRunResult) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            findingsOverview(result)
            stepTable(result)
            hikariPoolTable(result)
        }
    }

    private func capacityDashboard(_ result: LoadTestRunResult) -> some View {
        let capacitySeries = result.steps.sorted {
            ($0.k6.actualRPS ?? .greatestFiniteMagnitude) < ($1.k6.actualRPS ?? .greatestFiniteMagnitude)
        }
        return VStack(alignment: .leading, spacing: 18) {
            AppSectionHeader(
                title: "용량 분석",
                subtitle: "Actual RPS가 증가할 때 latency와 서버 자원이 어떻게 변하는지 비교합니다.",
                eyebrow: "용량 분석",
                icon: "chart.xyaxis.line"
            )
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 430), spacing: 16)], spacing: 16) {
                capacityCharts(capacitySeries)
            }
        }
    }

    @ViewBuilder
    private func capacityCharts(_ capacitySeries: [CombinedStepResult]) -> some View {
        capacityChart("Actual RPS와 지연 시간", "Latency ms", capacitySeries, [
            .init("p95", { $0.k6.p95Milliseconds }), .init("p99", { $0.k6.p99Milliseconds })
        ])
        capacityChart("Actual RPS와 CPU", "Percent", capacitySeries, [
            .init("Process CPU", { $0.spring.processCPUMaximumPercent }),
            .init("System CPU", { $0.spring.systemCPUMaximumPercent })
        ], yDomain: 0...100)
        capacityChart("Actual RPS와 Heap", "Percent", capacitySeries, [
            .init("Heap", { $0.spring.heapUsageMaximumPercent })
        ], yDomain: 0...100)
        capacityChart("Actual RPS와 GC pause", "Milliseconds", capacitySeries, [
            .init("GC Pause", { $0.spring.gcPauseTotalMilliseconds })
        ])
        capacityChart("Actual RPS와 Hikari 사용률", "Percent", capacitySeries, [
            .init("Hikari", { $0.spring.hikari?.utilizationMaximumPercent })
        ], yDomain: 0...100)
        capacityChart("Actual RPS와 Hikari 대기", "Threads", capacitySeries, [
            .init("Pending", { $0.spring.hikari?.pendingMaximum })
        ])
        capacityChart("Actual RPS와 연결 획득 시간", "Milliseconds", capacitySeries, [
            .init("Acquire", { $0.spring.hikari?.acquireAverageMilliseconds })
        ])
        capacityChart("Actual RPS와 Tomcat 사용률", "Percent", capacitySeries, [
            .init("Tomcat", { $0.spring.tomcatThreadUtilizationMaximumPercent })
        ], yDomain: 0...100)
    }

    private func timelineDashboard(_ result: LoadTestRunResult) -> some View {
        let timelineSeries = timeline(result)
        let timeScale = timelineScale(timelineSeries)
        return VStack(alignment: .leading, spacing: 18) {
            AppSectionHeader(
                title: "통합 타임라인",
                subtitle: "모든 그래프는 테스트 시작 기준의 동일한 시간축을 사용합니다. step 사이의 선은 연결하지 않습니다.",
                eyebrow: "통합 타임라인",
                icon: "waveform.path.ecg"
            )
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 720), spacing: 18)], spacing: 18) {
                timelineCharts(timelineSeries, timeScale: timeScale)
            }
        }
    }

    @ViewBuilder
    private func timelineCharts(_ points: [UITimelinePoint], timeScale: StableChartScale) -> some View {
        pairedTimelineChart("처리량 · Process CPU", points, xScale: timeScale,
            topLabel: "Actual RPS", top: [.init("Actual RPS", source: .k6, { $0.actualRPS })],
            bottomLabel: "CPU %", bottom: [.init("Process CPU", source: .spring, { $0.processCPUPercent })],
            bottomDomain: 0...100)
        pairedTimelineChart("지연 시간 · Hikari 대기", points, xScale: timeScale,
            topLabel: "Latency ms", top: [.init("p95", source: .k6, { $0.p95Milliseconds }), .init("p99", source: .k6, { $0.p99Milliseconds })],
            bottomLabel: "Pending", bottom: [.init("Pending", source: .spring, { $0.hikariPending })])
        pairedTimelineChart("지연 시간 · Hikari 사용률", points, xScale: timeScale,
            topLabel: "Latency ms", top: [.init("p95", source: .k6, { $0.p95Milliseconds }), .init("p99", source: .k6, { $0.p99Milliseconds })],
            bottomLabel: "Hikari %", bottom: [.init("Utilization", source: .spring, { $0.hikariUtilizationPercent })],
            bottomDomain: 0...100)
        pairedTimelineChart("Heap · GC pause", points, xScale: timeScale,
            topLabel: "Heap %", top: [.init("Heap", source: .spring, { $0.heapUsagePercent })],
            bottomLabel: "GC ms", bottom: [.init("GC Pause", source: .spring, { $0.gcPauseMilliseconds })],
            topDomain: 0...100)
        timelineChart("Tomcat thread", "Threads", points, xScale: timeScale, [
            .init("Busy", source: .spring, { $0.tomcatBusy }), .init("Max", source: .spring, { $0.tomcatMaximum })
        ])
        timelineChart("Hikari connection", "Connections", points, xScale: timeScale, [
            .init("Active", source: .spring, { $0.hikariActive }), .init("Idle", source: .spring, { $0.hikariIdle }),
            .init("Max", source: .spring, { $0.hikariMaximum })
        ])
        timelineChart("Hikari 연결 획득 시간", "Milliseconds", points, xScale: timeScale, [
            .init("Acquire", source: .spring, { $0.hikariAcquireMilliseconds })
        ])
        timelineChart("서버 요청 처리량", "Requests/s", points, xScale: timeScale, [
            .init("Server RPS", source: .spring, { $0.serverRequestRate })
        ])
    }

    private func diagnosticsDashboard(_ result: LoadTestRunResult) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            findings(result)
            stepTable(result)
            hikariPoolTable(result)
        }
    }

    private func stepTable(_ result: LoadTestRunResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(
                title: "단계별 비교",
                subtitle: "k6 결과와 Spring Boot 내부 상태를 같은 RPS 단계에서 비교합니다.",
                eyebrow: "단계 비교",
                icon: "tablecells"
            )

            AppCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    tablePanelHeader("k6 트래픽 · 지연", subtitle: "Actual RPS와 latency는 k6 시계열의 단계별 요약입니다.")
                    Divider().overlay(LTATheme.border)
                    ScrollView(.horizontal) {
                        Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 12) {
                            GridRow {
                                tableHeader("Target RPS")
                                tableHeader("Actual RPS")
                                tableHeader("p50")
                                tableHeader("p95")
                                tableHeader("p99")
                                tableHeader("오류율")
                                tableHeader("Active VUs")
                                tableHeader("Dropped")
                                tableHeader("상태")
                            }
                            Divider().gridCellColumns(9)
                            ForEach(result.steps) { step in
                                GridRow {
                                    tableValue("\(step.k6.targetRPS)")
                                    tableValue(formatted(step.k6.actualRPS))
                                    tableValue(formatted(step.k6.p50Milliseconds, suffix: " ms"))
                                    tableValue(formatted(step.k6.p95Milliseconds, suffix: " ms"))
                                    tableValue(formatted(step.k6.p99Milliseconds, suffix: " ms"))
                                    tableValue(formatted(step.k6.errorRatePercent, suffix: "%"))
                                    tableValue(formatted(step.k6.activeVUsMaximum))
                                    tableValue(formatted(step.k6.droppedIterations))
                                    ResultStatus(step: step)
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                    }
                }
            }

            AppCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    tablePanelHeader("Spring Boot 리소스", subtitle: "Load phase의 평균·최대 지표입니다. N/A는 0이 아니라 미수집 상태입니다.")
                    Divider().overlay(LTATheme.border)
                    ScrollView(.horizontal) {
                        Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 12) {
                            GridRow {
                                tableHeader("단계")
                                tableHeader("App CPU")
                                tableHeader("System CPU")
                                tableHeader("Heap")
                                tableHeader("GC Pause")
                                tableHeader("Hikari Active/Max")
                                tableHeader("Pending")
                                tableHeader("Acquire")
                                tableHeader("Tomcat Busy")
                                tableHeader("Server RPS")
                                tableHeader("Server Error")
                                tableHeader("Scrape")
                            }
                            Divider().gridCellColumns(12)
                            ForEach(result.steps) { step in
                                GridRow {
                                    tableValue("\(step.k6.targetRPS) RPS")
                                    tableValue(formatted(step.spring.processCPUAveragePercent, suffix: "%"))
                                    tableValue(formatted(step.spring.systemCPUAveragePercent, suffix: "%"))
                                    tableValue(formatted(step.spring.heapUsageMaximumPercent, suffix: "%"))
                                    tableValue(formatted(step.spring.gcPauseTotalMilliseconds, suffix: " ms"))
                                    tableValue("\(formatted(step.spring.hikari?.activeMaximum))/\(formatted(step.spring.hikari?.maximumConnections))")
                                    tableValue(formatted(step.spring.hikari?.pendingMaximum))
                                    tableValue(formatted(step.spring.hikari?.acquireAverageMilliseconds, suffix: " ms"))
                                    tableValue(formatted(step.spring.tomcatBusyAverage))
                                    tableValue(formatted(step.spring.serverRequestRate))
                                    tableValue(formatted(step.spring.serverErrorRatePercent, suffix: "%"))
                                    tableValue(scrapeCountLabel(step.spring))
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func hikariPoolTable(_ result: LoadTestRunResult) -> some View {
        if result.steps.contains(where: { !$0.spring.hikariPools.isEmpty }) {
            VStack(alignment: .leading, spacing: 12) {
                AppSectionHeader(
                    title: "HikariCP 풀 상세",
                    subtitle: "여러 connection pool을 개별로 비교하고 Total 합계를 함께 확인합니다.",
                    eyebrow: "커넥션 풀",
                    icon: "cylinder.split.1x2"
                )

                AppCard(padding: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        tablePanelHeader("Connection pool", subtitle: "Active / Max와 Pending은 pool 여유를 판단하는 핵심 지표입니다.")
                        Divider().overlay(LTATheme.border)
                    ScrollView(.horizontal) {
                        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 9) {
                            GridRow {
                                tableHeader("단계")
                                tableHeader("풀")
                                tableHeader("Active Avg")
                                tableHeader("Active Max")
                                tableHeader("Configured Max")
                                tableHeader("Pending Max")
                                tableHeader("Utilization Max")
                            }
                            Divider().gridCellColumns(7)
                            ForEach(result.steps) { step in
                                ForEach(step.spring.hikariPools.keys.sorted(), id: \.self) { pool in
                                    let summary = step.spring.hikariPools[pool]
                                    GridRow {
                                        tableValue(step.stepID)
                                        tableValue(pool)
                                        tableValue(formatted(summary?.activeAverage))
                                        tableValue(formatted(summary?.activeMaximum))
                                        tableValue(formatted(summary?.maximumConnections))
                                        tableValue(formatted(summary?.pendingMaximum))
                                        tableValue(formatted(summary?.utilizationMaximumPercent, suffix: "%"))
                                    }
                                }
                                if let total = step.spring.hikariTotal {
                                    GridRow {
                                        tableValue(step.stepID)
                                        tableValue("Total")
                                        tableValue(formatted(total.activeAverage))
                                        tableValue(formatted(total.activeMaximum))
                                        tableValue(formatted(total.maximumConnections))
                                        tableValue(formatted(total.pendingMaximum))
                                        tableValue(formatted(total.utilizationMaximumPercent, suffix: "%"))
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 16)
                    }
                    }
                }
            }
        }
    }

    private func capacityChart(
        _ title: String,
        _ yLabel: String,
        _ steps: [CombinedStepResult],
        _ series: [MetricSeries<CombinedStepResult>],
        yDomain: ClosedRange<Double>? = nil
    ) -> some View {
        let points = series.flatMap { metric in
            steps.compactMap { step -> (x: Double, y: Double)? in
                guard let actual = step.k6.actualRPS,
                      let value = metric.value(step),
                      actual.isFinite,
                      value.isFinite else { return nil }
                return (actual, value)
            }
        }
        let hasData = !points.isEmpty
        let xScale = StableChartScale.make(
            values: steps.compactMap(\.k6.actualRPS).filter(\.isFinite)
        )
        let yScale = chartScale(values: points.map(\.y), fixedDomain: yDomain)
        return ChartCard(title: title, helpText: chartHelp(for: title), contentHeight: 280) {
            if hasData {
                let chart = Chart {
                    ForEach(series) { metric in
                        ForEach(steps) { step in
                            if let actual = step.k6.actualRPS,
                               let value = metric.value(step),
                               actual.isFinite,
                               value.isFinite {
                                LineMark(x: .value("Actual RPS", actual), y: .value(yLabel, value))
                                    .foregroundStyle(by: .value("Series", metric.name))
                                PointMark(x: .value("Actual RPS", actual), y: .value(yLabel, value))
                                    .foregroundStyle(by: .value("Series", metric.name))
                            }
                        }
                    }
                }
                .chartForegroundStyleScale(
                    domain: series.map(\.name),
                    range: series.map { chartColor(for: $0.name) }
                )
                .chartXScale(domain: xScale.domain)
                .chartXAxisLabel("Actual RPS")
                .chartYAxisLabel(yLabel)
                .chartXAxis {
                    AxisMarks(values: xScale.ticks)
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: yScale.ticks)
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
                styledChart(chart, scale: yScale)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                    .accessibilityValue(chartAccessibilitySummary(
                        title: title,
                        seriesNames: series.map(\.name),
                        values: points.map(\.y)
                    ))
            } else {
                ChartEmptyState()
            }
        }
    }

    private func timelineChart(
        _ title: String,
        _ yLabel: String,
        _ points: [UITimelinePoint],
        xScale: StableChartScale,
        _ series: [MetricSeries<UITimelinePoint>]
    ) -> some View {
        ChartCard(title: title, helpText: chartHelp(for: title), contentHeight: 310) {
            timelinePlot(points, series: series, yLabel: yLabel, xScale: xScale)
        }
    }

    private func pairedTimelineChart(
        _ title: String,
        _ points: [UITimelinePoint],
        xScale: StableChartScale,
        topLabel: String,
        top: [MetricSeries<UITimelinePoint>],
        bottomLabel: String,
        bottom: [MetricSeries<UITimelinePoint>],
        topDomain: ClosedRange<Double>? = nil,
        bottomDomain: ClosedRange<Double>? = nil
    ) -> some View {
        ChartCard(title: title, helpText: chartHelp(for: title), contentHeight: 576) {
            VStack(spacing: 16) {
                timelinePlot(points, series: top, yLabel: topLabel, xScale: xScale, yDomain: topDomain)
                    .frame(height: 280)
                timelinePlot(points, series: bottom, yLabel: bottomLabel, xScale: xScale, yDomain: bottomDomain)
                    .frame(height: 280)
            }
        }
    }

    private func timelinePlot(
        _ points: [UITimelinePoint],
        series: [MetricSeries<UITimelinePoint>],
        yLabel: String,
        xScale: StableChartScale,
        yDomain: ClosedRange<Double>? = nil
    ) -> some View {
        let valuesByMetric = series.map { timelineValues(points, metric: $0) }
        let values = valuesByMetric.flatMap { $0 }
        let hasData = !values.isEmpty
        let yScale = chartScale(values: values.map(\.value), fixedDomain: yDomain)
        return Group {
            if hasData {
                let chart = Chart {
                    ForEach(series.indices, id: \.self) { index in
                        let metric = series[index]
                        let values = valuesByMetric[index]
                        ForEach(values) { point in
                            LineMark(
                                x: .value("Elapsed s", point.elapsedSeconds),
                                y: .value(yLabel, point.value),
                                series: .value("Segment", point.segmentID)
                            )
                            .foregroundStyle(by: .value("Series", metric.name))
                            if values.count <= 80 {
                                PointMark(x: .value("Elapsed s", point.elapsedSeconds), y: .value(yLabel, point.value))
                                    .foregroundStyle(by: .value("Series", metric.name))
                                    .symbolSize(18)
                            }
                        }
                    }
                }
                .chartForegroundStyleScale(
                    domain: series.map(\.name),
                    range: series.map { chartColor(for: $0.name) }
                )
                .chartXScale(domain: xScale.domain)
                .chartXAxisLabel("테스트 경과 시간 (초)")
                .chartYAxisLabel(yLabel)
                .chartXAxis {
                    AxisMarks(values: xScale.ticks)
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: yScale.ticks)
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
                styledChart(chart, scale: yScale)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(yLabel)
                    .accessibilityValue(chartAccessibilitySummary(
                        title: yLabel,
                        seriesNames: series.map(\.name),
                        values: values.map(\.value)
                    ))
            } else {
                ChartEmptyState()
            }
        }
    }

    @ViewBuilder
    private func styledChart<Content: View>(
        _ chart: Content,
        scale: StableChartScale
    ) -> some View {
        chart.chartYScale(domain: scale.domain)
    }

    private func chartHelp(for title: String) -> String {
        switch title {
        case "Actual RPS와 지연 시간":
            return "X축은 k6가 실제로 달성한 초당 요청 수입니다. p95/p99는 각각 요청의 95%/99%가 해당 시간 안에 끝났다는 뜻이며, RPS가 증가할 때 급격히 상승하면 포화 구간일 수 있습니다."
        case "Actual RPS와 CPU":
            return "Process CPU는 애플리케이션 JVM 프로세스, System CPU는 호스트 전체의 단계별 최대 사용률입니다. 처리량 증가와 함께 100%에 가까워지면 CPU가 병목일 가능성이 있습니다."
        case "Actual RPS와 Heap":
            return "각 부하 단계에서 JVM 최대 Heap 대비 사용량의 최댓값입니다. 높은 값이 계속 유지되거나 단계마다 상승하면 메모리 압박을 의심할 수 있지만, 이 그래프만으로 메모리 누수를 확정할 수는 없습니다."
        case "Actual RPS와 GC pause":
            return "각 부하 단계 동안 GC로 애플리케이션 실행이 멈춘 누적 시간입니다. 처리량과 함께 크게 증가하고 지연 시간도 상승하면 GC 압박 가능성이 있습니다."
        case "Actual RPS와 Hikari 사용률":
            return "HikariCP의 최대 사용률(Active connection / Configured Max)입니다. 100%에 가까우면서 Pending 또는 연결 획득 시간이 증가하면 DB connection pool 포화를 의심할 수 있습니다."
        case "Actual RPS와 Hikari 대기":
            return "DB connection을 얻지 못해 기다린 스레드 수의 단계별 최댓값입니다. 0보다 큰 값이 반복되면 pool 크기 또는 느린 SQL을 함께 확인해야 합니다."
        case "Actual RPS와 연결 획득 시간":
            return "HikariCP에서 DB connection을 빌리는 데 걸린 단계별 평균 시간입니다. 처리량 증가에 따라 상승하면 connection 경합 또는 DB 응답 지연 가능성이 있습니다."
        case "Actual RPS와 Tomcat 사용률":
            return "Tomcat 최대 worker thread 대비 busy thread의 단계별 최대 비율입니다. 100%에 가까우면 요청이 thread를 기다리며 지연될 수 있습니다."
        case "처리량 · Process CPU":
            return "동일한 시간축에서 위 그래프는 k6 Actual RPS, 아래 그래프는 JVM Process CPU를 표시합니다. RPS가 일정한데 CPU만 상승하거나 CPU 포화와 동시에 Actual RPS가 꺾이는지 확인합니다."
        case "지연 시간 · Hikari 대기":
            return "위 그래프는 시간 구간별 p95/p99 응답 시간, 아래 그래프는 DB connection을 기다리는 스레드 수입니다. 두 값이 같은 시점에 상승하면 connection pool 또는 SQL 병목 후보입니다."
        case "지연 시간 · Hikari 사용률":
            return "위 그래프의 p95/p99는 요청 지연 시간, 아래 Utilization은 Active connection / Configured Max 비율입니다. 사용률이 100%에 가까워질 때 지연도 상승하는지 비교합니다."
        case "Heap · GC pause":
            return "위 그래프는 JVM Heap 사용률, 아래 그래프는 직전 Spring Metrics 수집 이후 증가한 GC pause 시간입니다. Heap 상승과 반복적인 pause spike가 함께 나타나는지 확인합니다."
        case "Tomcat thread":
            return "Busy는 현재 요청을 처리 중인 Tomcat worker thread, Max는 설정된 최대 thread 수입니다. Busy가 Max에 근접하면 server thread 포화 가능성이 있습니다."
        case "Hikari connection":
            return "Active는 사용 중, Idle은 대기 중, Max는 설정된 최대 DB connection 수입니다. Active가 Max에 붙고 Idle이 0에 가까우면 pool 여유가 없습니다."
        case "Hikari 연결 획득 시간":
            return "각 Spring Metrics 수집 구간에서 새로 완료된 DB connection 획득의 평균 시간입니다. spike가 Hikari 사용률·Pending·응답 지연과 동시에 나타나는지 확인합니다."
        case "서버 요청 처리량":
            return "Spring HTTP 요청 counter의 수집 구간별 증가량을 경과 시간으로 나눈 서버 처리 RPS입니다. k6 Actual RPS와 차이가 크면 실패, 누락 또는 서버 처리 병목을 확인해야 합니다."
        default:
            return "그래프의 축과 범례를 함께 비교해 부하 증가에 따른 지표 변화를 확인합니다."
        }
    }

    private func chartColor(for name: String) -> Color {
        let normalized = name.lowercased()
        if normalized.contains("system") { return LTATheme.systemCPU }
        if normalized == "max" { return LTATheme.textSecondary }
        if normalized == "idle" { return LTATheme.success }
        if normalized.contains("acquire") { return LTATheme.teal }
        if normalized.contains("server") { return LTATheme.cyan }
        return LTATheme.seriesColor(name)
    }

    private func findingsOverview(_ result: LoadTestRunResult) -> some View {
        let allFindings = result.steps.flatMap(\.findings).sorted {
            severityRank($0.severity) > severityRank($1.severity)
        }
        let warningCount = result.steps.reduce(0) { $0 + $1.spring.warnings.count }
        let visibleFindings = Array(allFindings.prefix(3))
        return AppCard(elevated: !allFindings.isEmpty || warningCount > 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    AppSectionHeader(
                        title: "먼저 확인할 신호",
                        subtitle: "관찰된 상관관계를 병목 후보로 표시합니다. 원인을 확정하지 않습니다.",
                        eyebrow: "핵심 신호",
                        icon: "lightbulb"
                    )
                    Spacer(minLength: 12)
                    HStack(spacing: 6) {
                        AppBadge(text: "\(allFindings.count)개 분석", tone: allFindings.isEmpty ? .success : .warning)
                        if warningCount > 0 {
                            AppBadge(text: "\(warningCount)개 수집 경고", tone: .warning)
                        }
                    }
                }

                if visibleFindings.isEmpty, warningCount == 0 {
                    Label("설정된 기준에서 병목 후보가 감지되지 않았습니다.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(LTATheme.successForeground)
                        .font(.callout.weight(.medium))
                } else {
                    ForEach(visibleFindings) { finding in
                        FindingRow(finding: finding, stepLabel: stepLabel(for: finding, in: result))
                    }
                    if warningCount > 0 {
                        Label("scrape 경고가 있어 해당 단계의 서버 내부 분석 신뢰도가 낮아질 수 있습니다.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(LTATheme.warningForeground)
                    }
                    if allFindings.count > visibleFindings.count || warningCount > 0 {
                        Button {
                            selectedSection = .diagnostics
                        } label: {
                            Label("전체 진단 보기", systemImage: "arrow.right")
                        }
                        .buttonStyle(SecondaryActionButtonStyle())
                    }
                }
            }
        }
    }

    private func findings(_ result: LoadTestRunResult) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            AppSectionHeader(
                title: "자동 분석",
                subtitle: "임계값과 지표 변화로 탐지한 병목 후보입니다.",
                eyebrow: "진단",
                icon: "stethoscope"
            )

            let hasAnyFinding = result.steps.contains { !$0.findings.isEmpty || !$0.spring.warnings.isEmpty }
            if !hasAnyFinding {
                AppCard {
                    Label("설정된 기준에서 병목 후보가 감지되지 않았습니다.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(LTATheme.successForeground)
                        .font(.callout.weight(.medium))
                }
            }

            ForEach(result.steps) { step in
                if !step.findings.isEmpty || !step.spring.warnings.isEmpty {
                    AppCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(step.stepID)
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(LTATheme.textPrimary)
                                AppBadge(text: "Target \(step.k6.targetRPS) RPS", tone: .info, icon: "gauge.with.dots.needle.bottom.50percent")
                                Spacer()
                            }

                            ForEach(Array(step.spring.warnings.enumerated()), id: \.offset) { _, warning in
                                Label(warning, systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout)
                                    .foregroundStyle(LTATheme.warningForeground)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(step.findings) { finding in
                                FindingRow(finding: finding, stepLabel: nil)
                            }
                        }
                    }
                }
            }

            AppCard {
                Label("분석 범위", systemImage: "scope")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LTATheme.textPrimary)
                Text("Spring Boot 메트릭은 JVM, 애플리케이션 내부 상태, HTTP 요청 및 Connection Pool 상태를 보여줍니다. MySQL 서버 내부 상태와 개별 SQL 병목은 포함하지 않습니다.")
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func timeline(_ result: LoadTestRunResult) -> [UITimelinePoint] {
        var values: [UITimelinePoint] = []
        for step in result.steps {
            values += step.k6.timeSeries.enumerated().map { index, point in
                UITimelinePoint(
                    id: "k6-\(step.stepID)-\(index)",
                    stepID: step.stepID,
                    source: .k6,
                    elapsedSeconds: max(0, point.timestamp.timeIntervalSince(result.startedAt)),
                    actualRPS: point.actualRPS,
                    p95Milliseconds: point.p95Milliseconds,
                    p99Milliseconds: point.p99Milliseconds
                )
            }
            values += (result.integratedTimeSeriesByStep[step.stepID] ?? []).enumerated().map { index, point in
                UITimelinePoint(
                    id: "spring-\(step.stepID)-\(index)",
                    stepID: step.stepID,
                    source: .spring,
                    elapsedSeconds: point.elapsedSeconds,
                    processCPUPercent: point.processCPUPercent,
                    heapUsagePercent: point.heapUsagePercent,
                    gcPauseMilliseconds: point.gcPauseMilliseconds,
                    hikariActive: point.hikariActive,
                    hikariIdle: point.hikariIdle,
                    hikariMaximum: point.hikariMaximum,
                    hikariPending: point.hikariPending,
                    hikariUtilizationPercent: point.hikariUtilizationPercent,
                    hikariAcquireMilliseconds: point.hikariAcquireMilliseconds,
                    tomcatBusy: point.tomcatBusy,
                    tomcatMaximum: point.tomcatMaximum,
                    serverRequestRate: point.serverRequestRate
                )
            }
        }
        return values.sorted { $0.elapsedSeconds < $1.elapsedSeconds }
    }

    private func timelineScale(_ points: [UITimelinePoint]) -> StableChartScale {
        StableChartScale.make(
            values: points.map(\.elapsedSeconds),
            nonNegative: true
        )
    }

    private func chartScale(
        values: [Double],
        fixedDomain: ClosedRange<Double>?
    ) -> StableChartScale {
        if let fixedDomain {
            if fixedDomain.lowerBound == 0, fixedDomain.upperBound == 100 {
                return .percent
            }
            return StableChartScale.make(
                bounds: fixedDomain,
                nonNegative: fixedDomain.lowerBound >= 0
            )
        }
        return StableChartScale.make(
            values: values,
            nonNegative: values.filter(\.isFinite).allSatisfy { $0 >= 0 }
        )
    }

    private func timelineValues(
        _ points: [UITimelinePoint],
        metric: MetricSeries<UITimelinePoint>
    ) -> [TimelineValuePoint] {
        let sourcePoints = points.filter { metric.source == nil || $0.source == metric.source }
        var segmentIndex = 0
        var previousStepID: String?
        var values: [TimelineValuePoint] = []

        for point in sourcePoints {
            if point.stepID != previousStepID {
                segmentIndex += 1
                previousStepID = point.stepID
            }
            guard let value = metric.value(point), value.isFinite else {
                segmentIndex += 1
                continue
            }
            values.append(TimelineValuePoint(
                id: "\(metric.id)-\(point.id)",
                elapsedSeconds: point.elapsedSeconds,
                value: value,
                segmentID: "\(metric.id)-\(segmentIndex)"
            ))
        }
        return values
    }

    private func maxActualRPS(_ steps: [CombinedStepResult]) -> Double? {
        steps.compactMap(\.k6.actualRPS).max()
    }

    private func maxP95(_ steps: [CombinedStepResult]) -> Double? {
        steps.compactMap(\.k6.p95Milliseconds).max()
    }

    private func maxP99(_ steps: [CombinedStepResult]) -> Double? {
        steps.compactMap(\.k6.p99Milliseconds).max()
    }

    private func maxErrorRate(_ steps: [CombinedStepResult]) -> Double? {
        steps.compactMap(\.k6.errorRatePercent).filter(\.isFinite).max()
    }

    private func maxProcessCPU(_ steps: [CombinedStepResult]) -> Double? {
        steps.compactMap(\.spring.processCPUMaximumPercent).filter(\.isFinite).max()
    }

    private func maxHeapUsage(_ steps: [CombinedStepResult]) -> Double? {
        steps.compactMap(\.spring.heapUsageMaximumPercent).filter(\.isFinite).max()
    }

    private func overallStatus(_ result: LoadTestRunResult) -> (title: String, tone: LTATone, icon: String) {
        let hasK6Issue = result.steps.contains {
            $0.k6.exitCode != 0
                || ($0.k6.errorRatePercent.map { $0 > 0 } ?? false)
                || ($0.k6.droppedIterations.map { $0 > 0 } ?? false)
        }
        if result.steps.contains(where: { $0.findings.contains(where: { $0.severity == .critical }) }) || hasK6Issue {
            return ("검토 필요", .critical, "exclamationmark.octagon.fill")
        }
        if result.steps.contains(where: { !$0.findings.isEmpty || !$0.spring.warnings.isEmpty }) {
            return ("주의 신호", .warning, "exclamationmark.triangle.fill")
        }
        if result.steps.allSatisfy({ !$0.spring.springMetricsAvailable }) {
            return ("k6 전용", .info, "chart.xyaxis.line")
        }
        return ("정상", .success, "checkmark.circle.fill")
    }

    private func scrapeReliability(_ result: LoadTestRunResult) -> (value: String, detail: String, tone: LTATone) {
        let total = result.steps.reduce(0) { $0 + $1.spring.scrapeCount }
        let failures = result.steps.reduce(0) { $0 + $1.spring.scrapeFailureCount }
        guard total > 0 else {
            return ("N/A", "미수집", .neutral)
        }
        let success = max(0, total - failures)
        let percentage = Double(success) / Double(total) * 100
        let tone: LTATone = failures == 0 ? .success : percentage >= 80 ? .warning : .critical
        return (formatted(percentage, digits: 0, suffix: "%"), "\(success)/\(total) 성공", tone)
    }

    private func scrapeCountLabel(_ summary: SpringStepSummary) -> String {
        guard summary.scrapeCount > 0 else { return "N/A" }
        return "\(max(0, summary.scrapeCount - summary.scrapeFailureCount))/\(summary.scrapeCount)"
    }

    private func stepLabel(for finding: AnalysisFinding, in result: LoadTestRunResult) -> String? {
        result.steps.first(where: { $0.findings.contains(where: { $0.id == finding.id }) })?.stepID
    }

    private func tablePanelHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LTATheme.textPrimary)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(LTATheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
    }

    private func chartAccessibilitySummary(title: String, seriesNames: [String], values: [Double]) -> String {
        let finiteValues = values.filter(\.isFinite)
        guard let minimum = finiteValues.min(), let maximum = finiteValues.max() else {
            return "수집된 데이터가 없습니다."
        }
        return "\(title) 차트입니다. \(seriesNames.joined(separator: ", "))의 관찰 범위는 \(formatted(minimum))에서 \(formatted(maximum))입니다."
    }

    private func tableHeader(_ value: String) -> some View {
        Text(value)
            .font(.caption.weight(.semibold))
            .foregroundStyle(LTATheme.textSecondary)
            .fixedSize()
    }

    private func severityRank(_ severity: AnalysisSeverity) -> Int {
        switch severity {
        case .info: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    private func tableValue(_ value: String) -> some View {
        Text(value)
            .font(.callout)
            .foregroundStyle(LTATheme.textPrimary)
            .monospacedDigit()
            .fixedSize()
    }

    private func regularDirectoryURL(_ url: URL) -> URL? {
        let standardized = url.standardizedFileURL
        guard let values = try? standardized.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true,
              values.isSymbolicLink != true else { return nil }
        return standardized.resolvingSymlinksInPath()
    }

    private func regularFileURL(named name: String, in directory: URL) -> URL? {
        let candidate = directory.appendingPathComponent(name).standardizedFileURL
        guard candidate.deletingLastPathComponent() == directory,
              let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true else { return nil }
        let resolved = candidate.resolvingSymlinksInPath()
        guard resolved.deletingLastPathComponent() == directory else { return nil }
        return resolved
    }
}

private struct MetricSeries<Root>: Identifiable {
    let id: String
    let name: String
    let source: TimelineSource?
    let value: (Root) -> Double?

    init(_ name: String, _ value: @escaping (Root) -> Double?) {
        id = name
        self.name = name
        source = nil
        self.value = value
    }

    init(_ name: String, source: TimelineSource, _ value: @escaping (Root) -> Double?) {
        id = name
        self.name = name
        self.source = source
        self.value = value
    }
}

private enum TimelineSource {
    case k6
    case spring
}

private struct TimelineValuePoint: Identifiable {
    let id: String
    let elapsedSeconds: Double
    let value: Double
    let segmentID: String
}

private struct UITimelinePoint: Identifiable {
    let id: String
    let stepID: String
    let source: TimelineSource
    let elapsedSeconds: Double
    var actualRPS: Double? = nil
    var p95Milliseconds: Double? = nil
    var p99Milliseconds: Double? = nil
    var processCPUPercent: Double? = nil
    var heapUsagePercent: Double? = nil
    var gcPauseMilliseconds: Double? = nil
    var hikariActive: Double? = nil
    var hikariIdle: Double? = nil
    var hikariMaximum: Double? = nil
    var hikariPending: Double? = nil
    var hikariUtilizationPercent: Double? = nil
    var hikariAcquireMilliseconds: Double? = nil
    var tomcatBusy: Double? = nil
    var tomcatMaximum: Double? = nil
    var serverRequestRate: Double? = nil
}

private struct ChartCard<Content: View>: View {
    let title: String
    let helpText: String
    let contentHeight: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        AppCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(LTATheme.textPrimary)
                    Spacer(minLength: 4)
                    AppInfoButton(title: title, message: helpText)
                }
                content()
                    .frame(height: contentHeight)
            }
        }
    }
}

private struct ChartEmptyState: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.xyaxis.line")
                .font(.title2)
            Text("수집된 지표가 없습니다")
                .font(.callout.weight(.medium))
            Text("Spring Metrics 연결, scrape 상태 또는 해당 metric 설정을 확인하세요.")
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(LTATheme.textSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct ResultStatus: View {
    let step: CombinedStepResult

    var body: some View {
        if step.k6.exitCode != 0
            || (step.k6.errorRatePercent.map { $0 > 0 } ?? false)
            || (step.k6.droppedIterations.map { $0 > 0 } ?? false) {
            Label("검토 필요", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(LTATheme.criticalForeground)
                .font(.caption.weight(.semibold))
        } else if let finding = step.findings.first {
            Label(severityTitle(finding.severity), systemImage: icon(for: finding.severity))
                .foregroundStyle(color(for: finding.severity))
                .font(.caption.weight(.semibold))
        } else if !step.spring.warnings.isEmpty || step.spring.counterResetDetected {
            Label("주의", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(LTATheme.warningForeground)
                .font(.caption.weight(.semibold))
        } else if !step.spring.springMetricsAvailable {
            Label("k6 전용", systemImage: "chart.xyaxis.line")
                .foregroundStyle(LTATheme.textSecondary)
                .font(.caption.weight(.medium))
        } else {
            Label("정상", systemImage: "checkmark.circle.fill")
                .foregroundStyle(LTATheme.successForeground)
                .font(.caption.weight(.semibold))
        }
    }

    private func icon(for severity: AnalysisSeverity) -> String {
        switch severity {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .critical: return "xmark.octagon"
        }
    }

    private func color(for severity: AnalysisSeverity) -> Color {
        switch severity {
        case .info: return LTATheme.infoForeground
        case .warning: return LTATheme.warningForeground
        case .critical: return LTATheme.criticalForeground
        }
    }

    private func severityTitle(_ severity: AnalysisSeverity) -> String {
        switch severity {
        case .info: return "참고"
        case .warning: return "주의"
        case .critical: return "중요"
        }
    }

}

private struct FindingRow: View {
    let finding: AnalysisFinding
    let stepLabel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(severityTitle, systemImage: icon)
                    .foregroundStyle(color)
                    .font(.subheadline.weight(.semibold))
                if let stepLabel {
                    Text(stepLabel)
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(LTATheme.textSecondary)
                }
                Spacer(minLength: 4)
                Text(readableRule)
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
                    .multilineTextAlignment(.trailing)
            }
            Text(finding.message)
                .font(.callout)
                .foregroundStyle(LTATheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !finding.evidence.isEmpty {
                Text(finding.evidence.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
                    .monospaced()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(color.opacity(0.18), lineWidth: 1)
        }
    }

    private var icon: String {
        switch finding.severity {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .critical: return "xmark.octagon"
        }
    }

    private var color: Color {
        switch finding.severity {
        case .info: return LTATheme.infoForeground
        case .warning: return LTATheme.warningForeground
        case .critical: return LTATheme.criticalForeground
        }
    }

    private var severityTitle: String {
        switch finding.severity {
        case .info: return "참고"
        case .warning: return "주의"
        case .critical: return "중요"
        }
    }

    private var readableRule: String {
        switch finding.rule {
        case "APPLICATION_CPU_SATURATION_CANDIDATE": return "Application CPU 포화 후보"
        case "HIKARI_SATURATION_CANDIDATE": return "Hikari 포화 후보"
        case "CONNECTION_ACQUIRE_DELAY_CANDIDATE": return "Connection 획득 지연 후보"
        case "CONNECTION_USAGE_INCREASE": return "Connection 사용시간 증가"
        case "GC_PRESSURE_CANDIDATE": return "GC 압박 후보"
        case "TOMCAT_THREAD_SATURATION_CANDIDATE": return "Tomcat Thread 포화 후보"
        case "NO_VISIBLE_SPRING_SATURATION": return "명확한 Spring 포화 신호 없음"
        case "SCRAPE_FAILURE_RATE": return "Metrics scrape 실패"
        case "METRICS_UNAVAILABLE": return "Spring Metrics 미수집"
        default: return finding.rule
        }
    }
}

private func formatted(_ value: Double?, digits: Int = 1, suffix: String = "") -> String {
    guard let value, value.isFinite else { return "N/A" }
    return String(format: "%.\(digits)f", value) + suffix
}
