import AppKit
import LoadTestCore
import SwiftUI
import UniformTypeIdentifiers

struct NewTestView: View {
    @ObservedObject var model: LoadTestAnalyzerViewModel

    @State private var showingCancelConfirmation = false
    @State private var showingSpringAdvanced = false
    @State private var showingHeaders = false
    @State private var showingDiscovery = false
    @State private var showingAnalysis = false
    @State private var discoverySearch = ""

    private var editingDisabled: Bool {
        model.isRunning || model.isTestingConnection
    }

    var body: some View {
        VStack(spacing: 0) {
            pageHero

            ViewThatFits(in: .horizontal) {
                wideLayout
                narrowLayout
            }
            .frame(maxHeight: .infinity)
        }
        .background(LTATheme.pageGradient.ignoresSafeArea())
        .confirmationDialog(
            "부하 테스트를 중지할까요?",
            isPresented: $showingCancelConfirmation,
            titleVisibility: .visible
        ) {
            Button("테스트 중지", role: .destructive) {
                model.cancelRun()
            }
            Button("계속 실행", role: .cancel) {}
        } message: {
            Text("현재 k6 실행과 Spring Metrics 수집이 중지됩니다. 지금까지의 결과는 저장되지 않을 수 있습니다.")
        }
    }

    private var pageHero: some View {
        AppCard(padding: 22, elevated: true) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(LTATheme.accent)
                    .frame(width: 48, height: 48)
                    .background(LTATheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text("새 부하 테스트")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(LTATheme.textPrimary)
                    Text("k6 시나리오와 Spring Boot 내부 메트릭을 한 번에 수집하고 분석합니다.")
                        .font(.callout)
                        .foregroundStyle(LTATheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 8) {
                    AppBadge(
                        text: model.springMetricsEnabled ? "Spring Metrics 포함" : "k6만 실행",
                        tone: model.springMetricsEnabled ? .info : .neutral,
                        icon: model.springMetricsEnabled ? "server.rack" : "bolt"
                    )
                    AppBadge(text: "⌘↩ 실행", tone: .neutral, icon: "keyboard")
                }
            }
        }
        .frame(maxWidth: 1_220)
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 18)
    }

    private var wideLayout: some View {
        HStack(alignment: .top, spacing: 20) {
            ScrollView {
                mainColumn
                    .frame(minWidth: 620, idealWidth: 760, maxWidth: 800, alignment: .leading)
                    .padding(.bottom, 28)
            }
            .frame(maxHeight: .infinity)

            ScrollView {
                reviewCard
                    .padding(.top, 2)
                    .padding(.bottom, 28)
            }
            .frame(width: 320)
        }
        .frame(maxWidth: 1_220, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 28)
    }

    private var narrowLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                mainColumn
                reviewCard
            }
            .frame(maxWidth: 800, alignment: .leading)
            .padding(.bottom, 28)
        }
        .padding(.horizontal, 28)
    }

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            environmentCard
            scheduleCard
            springMetricsCard
            analysisCard
        }
    }

    private var environmentCard: some View {
        AppCard {
            VStack(alignment: .leading, spacing: 18) {
                AppSectionHeader(
                    title: "실행 환경",
                    subtitle: "k6 스크립트와 결과가 저장될 위치를 지정합니다.",
                    eyebrow: "STEP 01",
                    icon: "terminal"
                )

                Divider().overlay(LTATheme.border)

                PathField(
                    title: "k6 JavaScript",
                    path: $model.scriptPath,
                    prompt: "k6 JavaScript 파일을 선택하세요",
                    selection: .file(allowedFileTypes: ["js"]),
                    isValid: model.scriptSelectionIsValid,
                    invalidMessage: "JavaScript 파일을 찾을 수 없습니다."
                )

                PathField(
                    title: "k6 실행 파일",
                    path: $model.k6Path,
                    prompt: "k6 실행 파일 경로",
                    selection: .file(allowedFileTypes: []),
                    isValid: model.k6SelectionIsValid,
                    invalidMessage: "실행 권한이 있는 k6 파일을 선택하세요."
                )

                PathField(
                    title: "결과 폴더",
                    path: $model.resultPath,
                    prompt: "결과를 저장할 폴더",
                    selection: .directory,
                    isValid: model.resultDestinationIsValid,
                    invalidMessage: "쓰기 가능한 결과 폴더를 지정하세요."
                )

                Text("k6는 PATH와 Homebrew 기본 경로에서 자동으로 찾습니다. 필요하면 `which k6` 결과를 직접 입력할 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(editingDisabled)
    }

    private var scheduleCard: some View {
        AppCard {
            VStack(alignment: .leading, spacing: 18) {
                AppSectionHeader(
                    title: "부하 계획",
                    subtitle: "RPS 단계별 baseline, load, cooldown 순서를 설정합니다.",
                    eyebrow: "STEP 02",
                    icon: "chart.bar.xaxis"
                )

                Divider().overlay(LTATheme.border)

                VStack(alignment: .leading, spacing: 9) {
                    fieldLabel("RPS 단계", detail: "쉼표로 구분된 정수")
                    TextField("10, 20, 50", text: $model.rpsStepsText)
                        .appInputChrome()
                        .accessibilityLabel("RPS 단계")

                    if model.selectedRPSSteps.isEmpty {
                        Label("1 이상의 RPS 값을 입력하세요.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(LTATheme.warningForeground)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(Array(model.selectedRPSSteps.enumerated()), id: \.offset) { _, rps in
                                    AppBadge(text: "\(rps) RPS", tone: .info, icon: "gauge.with.dots.needle.bottom.50percent")
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 12) {
                    DurationField(
                        title: "Baseline",
                        value: $model.baselineDurationSeconds,
                        label: "Baseline 시간",
                        helpText: "각 RPS 단계의 부하를 시작하기 전에 서버의 평상시 메트릭을 수집하는 시간입니다. Load 결과와 비교할 기준선으로 사용됩니다. 0초로 설정하면 baseline 샘플이 충분히 수집되지 않을 수 있습니다."
                    )
                    DurationField(
                        title: "Load",
                        value: $model.loadDurationSeconds,
                        label: "Load 시간",
                        helpText: "선택한 Target RPS로 k6 부하를 발생시키는 시간입니다. Actual RPS, p95·p99, 오류율과 Spring Boot 메트릭을 분석하는 핵심 구간입니다."
                    )
                    DurationField(
                        title: "Cooldown",
                        value: $model.cooldownDurationSeconds,
                        label: "Cooldown 시간",
                        helpText: "k6 부하가 끝난 뒤 메트릭을 추가로 수집하는 시간입니다. 누적 counter delta 계산과 부하 종료 후 서버 상태 확인에 사용됩니다. 0초로 설정하면 종료 직후 샘플이 부족할 수 있습니다."
                    )
                }

                if !timingsAreValid {
                    validationMessage("Load는 0초 초과, Baseline과 Cooldown은 0초 이상이어야 합니다.")
                }

                phaseTimeline

                HStack(spacing: 10) {
                    Image(systemName: "clock.badge.checkmark")
                        .foregroundStyle(LTATheme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("예상 실행 시간")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LTATheme.textSecondary)
                        Text(formattedDuration(model.estimatedRunDurationSeconds))
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(LTATheme.textPrimary)
                    }
                    Spacer()
                    Text("총 \(model.selectedRPSSteps.count)단계")
                        .font(.caption)
                        .foregroundStyle(LTATheme.textSecondary)
                }
                .padding(12)
                .background(LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(LTATheme.border, lineWidth: 1)
                }
            }
        }
        .disabled(editingDisabled)
    }

    private var phaseTimeline: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("단계 실행 순서")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LTATheme.textSecondary)

            HStack(spacing: 6) {
                PhaseBlock(title: "Baseline", duration: model.baselineDurationSeconds, tone: LTATheme.accent)
                PhaseBlock(title: "Load", duration: model.loadDurationSeconds, tone: LTATheme.success)
                PhaseBlock(title: "Cooldown", duration: model.cooldownDurationSeconds, tone: LTATheme.warning)
            }
        }
    }

    private var springMetricsCard: some View {
        AppCard {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 12) {
                    AppSectionHeader(
                        title: "Spring Boot 메트릭",
                        subtitle: "테스트 중 /actuator/prometheus를 주기적으로 수집합니다.",
                        eyebrow: "STEP 03",
                        icon: "server.rack"
                    )
                    Toggle("", isOn: $model.springMetricsEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(LTATheme.accent)
                        .accessibilityLabel("Spring Boot 메트릭 활성화")
                }

                Divider().overlay(LTATheme.border)

                if model.springMetricsEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        fieldLabel("Metrics Endpoint URL", detail: "로컬 또는 private network 권장")
                        HStack(spacing: 9) {
                            TextField(
                                "http://127.0.0.1:9292/actuator/prometheus",
                                text: $model.endpointURLText
                            )
                            .appInputChrome()
                            .textContentType(.URL)
                            .accessibilityLabel("Spring Metrics endpoint URL")

                            connectionBadge
                        }
                        if !model.springEndpointIsValid {
                            validationMessage("http 또는 https 형식의 endpoint URL을 입력하세요. URL 인증 정보는 Header로 분리해야 합니다.")
                        }
                    }

                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 7) {
                            fieldLabel("Scrape interval", detail: "1~10초")
                            Slider(value: $model.scrapeIntervalSeconds, in: 1...10, step: 1)
                                .tint(LTATheme.accent)
                                .accessibilityLabel("Scrape interval")
                        }
                        Text("\(model.scrapeIntervalSeconds, specifier: "%.0f")초")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(LTATheme.textPrimary)
                            .frame(width: 42, alignment: .trailing)
                    }

                    DisclosureGroup(isExpanded: $showingSpringAdvanced) {
                        springAdvancedContent
                            .padding(.top, 10)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "slider.horizontal.3")
                                .foregroundStyle(LTATheme.accent)
                            Text("고급 수집 설정")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LTATheme.textPrimary)
                            Spacer()
                            Text("timeout · headers · discovery")
                                .font(.caption)
                                .foregroundStyle(LTATheme.textSecondary)
                        }
                    }
                    .tint(LTATheme.textPrimary)

                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield")
                            .foregroundStyle(LTATheme.success)
                        Text("Secret header 값은 UI 외부에 원문으로 저장하거나 표시하지 않습니다.")
                            .font(.caption)
                            .foregroundStyle(LTATheme.textSecondary)
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "chart.xyaxis.line")
                            .foregroundStyle(LTATheme.textSecondary)
                        Text("Spring Boot 메트릭 없이 k6 결과만 생성합니다. 서버 내부 병목 분석은 제한됩니다.")
                            .font(.callout)
                            .foregroundStyle(LTATheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(13)
                    .background(LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
        }
        .disabled(editingDisabled)
    }

    private var connectionBadge: some View {
        Group {
            if model.isTestingConnection {
                AppBadge(text: "연결 중", tone: .info, icon: "arrow.triangle.2.circlepath")
            } else if !model.springConfigurationIsValid {
                AppBadge(text: "확인 필요", tone: .warning, icon: "exclamationmark.triangle.fill")
            } else if model.hasCurrentSpringDiscovery {
                AppBadge(text: "연결됨", tone: .success, icon: "checkmark.circle.fill")
            } else if model.discovery != nil {
                AppBadge(text: "재확인 필요", tone: .warning, icon: "arrow.clockwise")
            } else {
                AppBadge(text: "연결 테스트 필요", tone: .neutral, icon: "network")
            }
        }
    }

    private var springAdvancedContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                DurationField(title: "연결 timeout", value: $model.connectionTimeoutSeconds, label: "Connection timeout")
                DurationField(title: "응답 timeout", value: $model.requestTimeoutSeconds, label: "Request timeout")
            }

            if !model.springTimeoutsAreValid {
                validationMessage("Connection/Request timeout은 0초보다 커야 합니다.")
            }

            Toggle("필수 metric으로 사용", isOn: $model.metricsRequired)
                .tint(LTATheme.accent)
                .help("연결 또는 필수 metric 검증에 실패하면 k6를 실행하지 않습니다.")

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Scrape 저장 형식")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(LTATheme.textPrimary)
                    Text("기본값은 정규화된 메트릭만 저장합니다.")
                        .font(.caption)
                        .foregroundStyle(LTATheme.textSecondary)
                }
                Spacer()
                Picker("Scrape 저장 형식", selection: $model.saveRawScrapes) {
                    Text("정규화된 메트릭만").tag(false)
                    Text("정규화 + 원본 Prometheus").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            DisclosureGroup(isExpanded: $showingHeaders) {
                headersSection
                    .padding(.top, 8)
            } label: {
                HStack {
                    Label("Custom HTTP headers", systemImage: "key.horizontal")
                    Spacer()
                    Text(model.headers.isEmpty ? "없음" : "\(model.headers.count)개")
                        .font(.caption)
                        .foregroundStyle(LTATheme.textSecondary)
                }
            }
            .tint(LTATheme.textPrimary)

            DisclosureGroup(isExpanded: $showingDiscovery) {
                discoverySection
                    .padding(.top, 8)
            } label: {
                HStack {
                    Label("Metric discovery", systemImage: "magnifyingglass")
                    Spacer()
                    if let discovery = model.discovery, model.hasCurrentSpringDiscovery {
                        Text("\(discovery.availableMetricNames.count)개 발견")
                            .font(.caption)
                            .foregroundStyle(LTATheme.successForeground)
                    } else if model.discovery != nil {
                        Text("재확인 필요")
                            .font(.caption)
                            .foregroundStyle(LTATheme.warningForeground)
                    } else {
                        Text("연결 테스트 후 표시")
                            .font(.caption)
                            .foregroundStyle(LTATheme.textSecondary)
                    }
                }
            }
            .tint(LTATheme.textPrimary)
        }
        .padding(14)
        .background(LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(LTATheme.border, lineWidth: 1)
        }
    }

    private var headersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("인증 및 내부 접근 헤더")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LTATheme.textPrimary)
                    Text("Authorization 또는 X-Internal-Token 등을 추가할 수 있습니다.")
                        .font(.caption)
                        .foregroundStyle(LTATheme.textSecondary)
                }
                Spacer()
                Button {
                    model.addHeader()
                } label: {
                    Label("헤더 추가", systemImage: "plus")
                }
                .buttonStyle(SecondaryActionButtonStyle())
            }

            if model.headers.isEmpty {
                Text("등록된 custom header가 없습니다.")
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
                    .padding(.vertical, 5)
            } else {
                ForEach($model.headers) { $header in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            TextField("이름", text: $header.name)
                                .appInputChrome()
                                .frame(minWidth: 130)
                                .accessibilityLabel("HTTP header 이름")

                            if header.isSecret {
                                SecureField("Secret 값", text: $header.value)
                                    .appInputChrome()
                                    .accessibilityLabel("Secret HTTP header 값")
                            } else {
                                TextField("값", text: $header.value)
                                    .appInputChrome()
                                    .accessibilityLabel("HTTP header 값")
                            }

                            Toggle("Secret", isOn: $header.isSecret)
                                .toggleStyle(.checkbox)
                                .fixedSize()
                                .font(.caption)
                                .foregroundStyle(LTATheme.textSecondary)

                            Button(role: .destructive) {
                                model.removeHeader(id: header.id)
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(LTATheme.criticalForeground)
                            .accessibilityLabel("HTTP header 삭제")
                        }

                        if header.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            validationMessage("Header 이름을 입력하세요.")
                        } else if header.name.contains("\n") || header.name.contains("\r")
                                    || header.value.contains("\n") || header.value.contains("\r") {
                            validationMessage("Header에는 줄바꿈을 사용할 수 없습니다.")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var discoverySection: some View {
        if let discovery = model.discovery {
            discoveryPanel(discovery)
        } else {
            HStack(spacing: 9) {
                Image(systemName: "network.slash")
                    .foregroundStyle(LTATheme.textSecondary)
                Text("연결 테스트를 완료하면 사용 가능한 metric과 Primary 대상을 선택할 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func discoveryPanel(_ discovery: SpringMetricDiscovery) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppBadge(text: "\(discovery.availableMetricNames.count) metrics", tone: .success, icon: "checkmark.circle")
                Spacer()
                Text("첫 scrape 기준")
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
            }

            if !discovery.mappings.isEmpty {
                DisclosureGroup("논리 metric 매핑") {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(discovery.mappings.keys.sorted(), id: \.self) { key in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(key)
                                    .foregroundStyle(LTATheme.textPrimary)
                                Spacer()
                                Text(discovery.mappings[key] ?? "N/A")
                                    .foregroundStyle(LTATheme.textSecondary)
                                    .monospaced()
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.top, 7)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                TextField("metric 이름 검색", text: $discoverySearch)
                    .appInputChrome()
                    .overlay(alignment: .trailing) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(LTATheme.textSecondary)
                            .padding(.trailing, 11)
                    }

                let filteredNames = discovery.availableMetricNames.filter {
                    discoverySearch.isEmpty || $0.localizedCaseInsensitiveContains(discoverySearch)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filteredNames, id: \.self) { name in
                            Text(name)
                                .font(.caption)
                                .foregroundStyle(LTATheme.textPrimary)
                                .monospaced()
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 128)
                .padding(9)
                .background(LTATheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(LTATheme.border, lineWidth: 1)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Picker("Primary Hikari pool", selection: $model.primaryHikariPool) {
                    Text("자동 / 전체 pool").tag("")
                    ForEach(discovery.hikariPools, id: \.self) { pool in
                        Text(pool).tag(pool)
                    }
                }

                Picker("Primary server URI", selection: $model.primaryServerURI) {
                    Text("전체 URI").tag("")
                    ForEach(discovery.serverURIs, id: \.self) { uri in
                        Text(uri).tag(uri)
                    }
                }
            }

            if !model.discoveryWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    AppBadge(text: "Discovery 경고", tone: .warning, icon: "exclamationmark.triangle.fill")
                    ForEach(model.discoveryWarnings, id: \.self) { warning in
                        Text(warning)
                            .font(.caption)
                            .foregroundStyle(LTATheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !model.hasCurrentSpringDiscovery {
                validationMessage("Endpoint 또는 인증 설정이 변경되었습니다. 연결 테스트를 다시 실행하세요.")
            }
        }
    }

    private var analysisCard: some View {
        AppCard {
            DisclosureGroup(isExpanded: $showingAnalysis) {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(
                        columns: [GridItem(.flexible()), GridItem(.flexible())],
                        alignment: .leading,
                        spacing: 10
                    ) {
                        ThresholdField(title: "Process CPU 평균", value: $model.processCPUAverageThreshold, suffix: "%")
                        ThresholdField(title: "Process CPU 최대", value: $model.processCPUMaxThreshold, suffix: "%")
                        ThresholdField(title: "p95 증가", value: $model.latencyIncreaseThreshold, suffix: "%")
                        ThresholdField(title: "Hikari 사용률", value: $model.hikariUtilizationThreshold, suffix: "%")
                        ThresholdField(title: "Acquire 평균", value: $model.acquireAverageThreshold, suffix: "ms")
                        ThresholdField(title: "GC overhead", value: $model.gcOverheadThreshold, suffix: "%")
                        ThresholdField(title: "Heap 사용률", value: $model.heapUsageThreshold, suffix: "%")
                        ThresholdField(title: "Tomcat 사용률", value: $model.tomcatUtilizationThreshold, suffix: "%")
                        ThresholdField(title: "Scrape 실패율", value: $model.scrapeFailureRateThreshold, suffix: "%")
                    }

                    Text("분석 문장은 관찰된 수치와 상관관계만 설명하며 원인을 확정하지 않습니다.")
                        .font(.caption)
                        .foregroundStyle(LTATheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !model.thresholdsAreValid {
                        validationMessage("백분율은 0~100, 증가율과 시간은 0 이상이어야 합니다.")
                    }
                }
                .padding(.top, 14)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LTATheme.accent)
                        .frame(width: 34, height: 34)
                        .background(LTATheme.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("분석 임계값")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LTATheme.textPrimary)
                        Text("병목 후보를 판단하는 기준값을 조정합니다.")
                            .font(.callout)
                            .foregroundStyle(LTATheme.textSecondary)
                    }
                    Spacer()
                    AppBadge(text: showingAnalysis ? "열림" : "기본값 사용", tone: .neutral, icon: "slider.horizontal.3")
                }
            }
            .tint(LTATheme.textPrimary)
        }
        .disabled(editingDisabled)
    }

    private var reviewCard: some View {
        AppCard(padding: 20, elevated: true) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("실행 검토")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LTATheme.textPrimary)
                        Text(model.isRunning ? "테스트가 실행 중입니다." : "설정을 확인하고 실행하세요.")
                            .font(.caption)
                            .foregroundStyle(LTATheme.textSecondary)
                    }
                    Spacer()
                    AppBadge(text: readinessLabel, tone: readinessTone, icon: readinessIcon)
                }

                Divider().overlay(LTATheme.border)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                    ReviewMetric(value: "\(model.selectedRPSSteps.count)", label: "단계", icon: "list.number", tint: LTATheme.accent)
                    ReviewMetric(value: formattedDuration(model.estimatedRunDurationSeconds), label: "예상 시간", icon: "clock", tint: LTATheme.teal)
                    ReviewMetric(value: model.springMetricsEnabled ? "ON" : "OFF", label: "Spring", icon: "server.rack", tint: model.springMetricsEnabled ? LTATheme.success : LTATheme.textSecondary)
                    ReviewMetric(value: model.scrapeIntervalSeconds.isFinite ? "\(Int(model.scrapeIntervalSeconds))초" : "N/A", label: "Scrape", icon: "arrow.triangle.2.circlepath", tint: LTATheme.purple)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("준비 상태")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LTATheme.textSecondary)
                    ReadinessRow(label: "JavaScript 파일", isReady: model.scriptSelectionIsValid)
                    ReadinessRow(label: "k6 실행 파일", isReady: model.k6SelectionIsValid)
                    ReadinessRow(label: "결과 폴더", isReady: model.resultDestinationIsValid)
                    ReadinessRow(label: "부하 계획", isReady: !model.selectedRPSSteps.isEmpty && timingsAreValid)
                    ReadinessRow(label: "Metrics 설정", isReady: !model.springMetricsEnabled || model.springConfigurationIsValid)
                    ReadinessRow(label: "분석 임계값", isReady: model.thresholdsAreValid)
                }
                .padding(12)
                .background(LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                if let message = model.statusMessage {
                    RunStatusView(message: message, kind: model.statusKind)
                }

                if model.isRunning {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("진행률")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LTATheme.textSecondary)
                            Spacer()
                            Text("\(Int(model.progress * 100))%")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(LTATheme.accent)
                        }
                        ProgressView(value: model.progress)
                            .progressViewStyle(.linear)
                            .tint(LTATheme.accent)
                            .accessibilityLabel("부하 테스트 진행률")
                            .accessibilityValue("\(Int(model.progress * 100)) 퍼센트")
                    }
                }

                VStack(spacing: 9) {
                    if model.springMetricsEnabled {
                        Button {
                            model.testConnection()
                        } label: {
                            if model.isTestingConnection {
                                ProgressView()
                                    .controlSize(.small)
                                Text("연결 확인 중")
                            } else {
                                Label("Spring 연결 테스트", systemImage: "network")
                            }
                        }
                        .buttonStyle(SecondaryActionButtonStyle())
                        .frame(maxWidth: .infinity)
                        .disabled(!model.canTestConnection)
                    }

                    if model.isRunning {
                        Button {
                            showingCancelConfirmation = true
                        } label: {
                            Label("테스트 중지", systemImage: "stop.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SecondaryActionButtonStyle(tone: .critical))
                        .keyboardShortcut(.cancelAction)
                    } else {
                        Button {
                            model.run()
                        } label: {
                            Label("테스트 실행", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryActionButtonStyle())
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(!model.canRun)
                    }
                }

                Text("실행 전 endpoint와 결과 폴더를 확인하세요. 테스트는 외부 서버에 임의 요청을 보내지 않습니다.")
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var readinessLabel: String {
        if model.isRunning { return "실행 중" }
        if model.canRun { return "실행 가능" }
        return "확인 필요"
    }

    private var readinessTone: LTATone {
        if model.isRunning { return .info }
        if model.canRun { return .success }
        return .warning
    }

    private var readinessIcon: String {
        if model.isRunning { return "waveform.path.ecg" }
        if model.canRun { return "checkmark.circle.fill" }
        return "exclamationmark.triangle.fill"
    }

    private var timingsAreValid: Bool {
        model.loadDurationSeconds.isFinite && model.loadDurationSeconds > 0
            && model.baselineDurationSeconds.isFinite && model.baselineDurationSeconds >= 0
            && model.cooldownDurationSeconds.isFinite && model.cooldownDurationSeconds >= 0
    }

    private func fieldLabel(_ title: String, detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LTATheme.textPrimary)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
            }
        }
    }

    private func validationMessage(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(LTATheme.warningForeground)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PathField: View {
    enum Selection {
        case file(allowedFileTypes: [String])
        case directory
    }

    let title: String
    @Binding var path: String
    let prompt: String
    let selection: Selection
    let isValid: Bool
    let invalidMessage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LTATheme.textPrimary)
                Spacer()
                if path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    AppBadge(text: "필수", tone: .warning, icon: "asterisk")
                } else if isValid {
                    AppBadge(text: "확인됨", tone: .success, icon: "checkmark")
                } else {
                    AppBadge(text: "확인 필요", tone: .warning, icon: "exclamationmark.triangle.fill")
                }
            }

            HStack(spacing: 8) {
                TextField(prompt, text: $path)
                    .appInputChrome()
                    .accessibilityLabel(title)
                Button("선택") {
                    choose()
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .accessibilityLabel("\(title) 선택")
            }

            if !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isValid {
                Label(invalidMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(LTATheme.warningForeground)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false

        switch selection {
        case .file(let allowedFileTypes):
            if !allowedFileTypes.isEmpty {
                panel.allowedContentTypes = allowedFileTypes.compactMap { UTType(filenameExtension: $0) }
            }
        case .directory:
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
        }

        panel.prompt = "선택"
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
        }
    }
}

private struct DurationField: View {
    let title: String
    @Binding var value: Double
    let label: String
    var helpText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LTATheme.textSecondary)
                Spacer(minLength: 4)
                if let helpText {
                    AppInfoButton(title: title, message: helpText)
                }
            }
            HStack(spacing: 6) {
                TextField("0", value: $value, format: .number)
                    .appInputChrome()
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 54)
                    .accessibilityLabel(label)
                Text("초")
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ThresholdField: View {
    let title: String
    @Binding var value: Double
    let suffix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(LTATheme.textSecondary)
            HStack(spacing: 5) {
                TextField(title, value: $value, format: .number)
                    .appInputChrome()
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                Text(suffix)
                    .font(.caption)
                    .foregroundStyle(LTATheme.textSecondary)
            }
        }
    }
}

private struct PhaseBlock: View {
    let title: String
    let duration: Double
    let tone: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LTATheme.textPrimary)
            Text(duration.isFinite ? "\(duration, specifier: "%.0f")초" : "N/A")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(LTATheme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tone.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(tone.opacity(0.25), lineWidth: 1)
        }
    }
}

private struct ReviewMetric: View {
    let value: String
    let label: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(LTATheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(LTATheme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct ReadinessRow: View {
    let label: String
    let isReady: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isReady ? LTATheme.success : LTATheme.textSecondary)
            Text(label)
                .font(.caption)
                .foregroundStyle(LTATheme.textPrimary)
            Spacer()
            Text(isReady ? "준비됨" : "확인 필요")
                .font(.caption2.weight(.medium))
                .foregroundStyle(isReady ? LTATheme.successForeground : LTATheme.warningForeground)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(isReady ? "준비됨" : "확인 필요")
    }
}

private struct RunStatusView: View {
    let message: String
    let kind: LoadTestAnalyzerViewModel.StatusKind

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: tone.icon)
                .foregroundStyle(tone.color)
            Text(message)
                .font(.caption)
                .foregroundStyle(LTATheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tone.color.opacity(0.22), lineWidth: 1)
        }
    }

    private var tone: LTATone {
        switch kind {
        case .info: return .info
        case .success: return .success
        case .warning: return .warning
        case .error: return .critical
        }
    }
}

private func formattedDuration(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "N/A" }
    let rounded = Int(seconds.rounded())
    let minutes = rounded / 60
    let remainder = rounded % 60
    if minutes > 0 {
        return "\(minutes)분 \(remainder)초"
    }
    return "\(remainder)초"
}
