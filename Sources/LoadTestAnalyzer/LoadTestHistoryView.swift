import AppKit
import LoadTestCore
import SwiftUI

/// Previous load-test runs are presented as immutable measurements with editable
/// presentation metadata (title and notes). The view delegates persistence and
/// deletion to the view model so the UI cannot accidentally mutate artifacts.
struct LoadTestHistoryView: View {
    @ObservedObject var model: LoadTestAnalyzerViewModel

    @State private var searchText = ""
    @State private var selectedID: String?
    @State private var editingItem: LoadTestHistoryItem?
    @State private var pendingDelete: LoadTestHistoryItem?
    @State private var isDeleteConfirmationPresented = false

    private var filteredItems: [LoadTestHistoryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.historyItems }
        return model.historyItems.filter { item in
            [
                item.displayTitle,
                item.title,
                item.notes,
                item.record.runID,
                item.record.targetRPS.map(String.init).joined(separator: " ")
            ]
            .joined(separator: " ")
            .localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedItem: LoadTestHistoryItem? {
        guard let selectedID else { return filteredItems.first }
        return model.historyItems.first { $0.id == selectedID } ?? filteredItems.first
    }

    var body: some View {
        VStack(spacing: 0) {
            pageHeader
            Divider().overlay(LTATheme.border)

            if let message = model.historyMessage, !model.isLoadingHistory, !model.historyItems.isEmpty {
                Label(message, systemImage: historyMessageIsWarning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .font(.caption)
                    .foregroundStyle(historyMessageTone.foregroundColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(historyMessageTone.color.opacity(0.08))
            }

            Group {
                if model.isLoadingHistory {
                    loadingState
                } else if model.historyItems.isEmpty {
                    emptyState
                } else {
                    GeometryReader { proxy in
                        if proxy.size.width >= 980 {
                            wideLayout
                        } else {
                            narrowLayout
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(LTATheme.pageGradient.ignoresSafeArea())
        .onAppear {
            model.refreshHistory()
            selectFirstItemIfNeeded()
        }
        .onChange(of: model.historyItems.map(\.id)) { _, _ in
            selectFirstItemIfNeeded()
        }
        .onChange(of: model.resultPath) { _, _ in
            selectedID = nil
            model.refreshHistory()
        }
        .onChange(of: searchText) { _, _ in
            if let selectedID, filteredItems.contains(where: { $0.id == selectedID }) { return }
            self.selectedID = filteredItems.first?.id
        }
        .sheet(isPresented: editingSheetBinding) {
            if let editingItem {
                HistoryMetadataEditor(item: editingItem) { title, notes in
                    model.updateHistory(editingItem, title: title, notes: notes)
                    self.editingItem = nil
                }
            }
        }
        .confirmationDialog(
            "기록을 휴지통으로 이동할까요?",
            isPresented: $isDeleteConfirmationPresented,
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { item in
            Button("휴지통으로 이동", role: .destructive) {
                model.deleteHistory(item)
                if selectedID == item.id { selectedID = nil }
                pendingDelete = nil
            }
            Button("취소", role: .cancel) {
                pendingDelete = nil
            }
        } message: { item in
            Text("‘\(item.displayTitle)’의 결과 폴더 전체가 휴지통으로 이동합니다. 측정 데이터는 수정되지 않습니다.")
        }
        .onDeleteCommand {
            if let selectedItem { requestDelete(selectedItem) }
        }
    }

    private var editingSheetBinding: Binding<Bool> {
        Binding(
            get: { editingItem != nil },
            set: { isPresented in
                if !isPresented { editingItem = nil }
            }
        )
    }

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 18) {
            AppSectionHeader(
                title: "부하테스트 기록",
                subtitle: "실행 결과를 다시 확인하고, 제목과 메모로 정리합니다.",
                eyebrow: "HISTORY",
                icon: "clock.arrow.circlepath"
            )

            Spacer(minLength: 16)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(LTATheme.textSecondary)
                    .accessibilityHidden(true)
                TextField("기록 검색", text: $searchText)
                    .appInputChrome()
                    .frame(width: 220)
                    .accessibilityLabel("부하테스트 기록 검색")
                Button {
                    model.refreshHistory()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(model.isLoadingHistory || model.isRunning)
                .help("기록 새로고침")
                .accessibilityLabel("부하테스트 기록 새로고침")
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
    }

    private var wideLayout: some View {
        HStack(alignment: .top, spacing: 18) {
            historyList
                .frame(minWidth: 360, idealWidth: 410, maxWidth: 470)
            detailPane
                .frame(minWidth: 500, maxWidth: .infinity)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .frame(maxWidth: 1_300, maxHeight: .infinity, alignment: .top)
    }

    private var narrowLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                historyList
                detailPane
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
        }
    }

    private var historyList: some View {
        AppCard(padding: 14, elevated: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("실행 목록")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(LTATheme.textPrimary)
                        Text("\(filteredItems.count)개 표시 · 최신순")
                            .font(.caption)
                            .foregroundStyle(LTATheme.textSecondary)
                    }
                    Spacer()
                    if !searchText.isEmpty {
                        Button("검색 지우기") { searchText = "" }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LTATheme.infoForeground)
                    }
                }

                Divider().overlay(LTATheme.border)

                if filteredItems.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(LTATheme.textSecondary)
                        Text("검색 결과가 없습니다")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(LTATheme.textPrimary)
                        Text("다른 제목, 메모 또는 Run ID를 검색해 보세요.")
                            .font(.caption)
                            .foregroundStyle(LTATheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                    .accessibilityElement(children: .combine)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(filteredItems, id: \.id) { item in
                                historyRow(item)
                            }
                        }
                    }
                    .frame(maxHeight: 620)
                    .scrollIndicators(.automatic)
                }
            }
        }
    }

    private func historyRow(_ item: LoadTestHistoryItem) -> some View {
        let isSelected = item.id == selectedID
        return Button {
            selectedID = item.id
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: item.record.requiresReview ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(item.record.requiresReview ? LTATheme.warning : LTATheme.success)
                        .frame(width: 28, height: 28)
                        .background(
                            (item.record.requiresReview ? LTATheme.warning : LTATheme.success).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.displayTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(LTATheme.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(item.record.startedAt, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(LTATheme.textSecondary)
                    }
                    Spacer(minLength: 5)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isSelected ? LTATheme.accent : LTATheme.textSecondary)
                        .accessibilityHidden(true)
                }

                HStack(spacing: 6) {
                    AppBadge(text: targetRPSLabel(item.record.targetRPS), tone: .info, icon: "gauge.with.dots.needle.bottom.50percent")
                    AppBadge(
                        text: item.record.requiresReview ? "검토 필요" : "정상",
                        tone: item.record.requiresReview ? .warning : .success,
                        icon: item.record.requiresReview ? "exclamationmark.triangle" : "checkmark"
                    )
                    if item.record.springMetricsAvailable {
                        AppBadge(text: "Spring", tone: .neutral, icon: "server.rack")
                    }
                }
                .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? LTATheme.accent.opacity(0.10) : LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(isSelected ? LTATheme.accent.opacity(0.48) : LTATheme.border, lineWidth: isSelected ? 1.4 : 1)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("결과 보기", systemImage: "chart.xyaxis.line") { open(item) }
            Button("제목 및 메모 수정", systemImage: "pencil") { editingItem = item }
                .disabled(model.isRunning)
            Divider()
            Button("휴지통으로 이동", systemImage: "trash", role: .destructive) { requestDelete(item) }
                .disabled(model.isRunning)
        }
        .accessibilityLabel("\(item.displayTitle), \(targetRPSLabel(item.record.targetRPS))")
        .accessibilityValue(isSelected ? "선택됨" : "")
        .accessibilityHint("선택하면 오른쪽에서 상세 결과를 확인할 수 있습니다.")
    }

    @ViewBuilder
    private var detailPane: some View {
        if let selectedItem {
            detailView(for: selectedItem)
        } else {
            AppCard(elevated: true) {
                VStack(spacing: 14) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(LTATheme.accent)
                    Text("기록을 선택하세요")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(LTATheme.textPrimary)
                    Text("왼쪽 목록에서 실행 결과를 선택하면 주요 지표와 보고서 링크가 표시됩니다.")
                        .font(.callout)
                        .foregroundStyle(LTATheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 420)
            }
        }
    }

    private func detailView(for item: LoadTestHistoryItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                AppCard(padding: 22, elevated: true) {
                    VStack(alignment: .leading, spacing: 17) {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 7) {
                                AppBadge(
                                    text: item.record.requiresReview ? "검토 필요" : "정상 완료",
                                    tone: item.record.requiresReview ? .warning : .success,
                                    icon: item.record.requiresReview ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                                )
                                Text(item.displayTitle)
                                    .font(.system(size: 25, weight: .bold, design: .rounded))
                                    .foregroundStyle(LTATheme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Run \(item.record.runID)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(LTATheme.textSecondary)
                                    .textSelection(.enabled)
                            }
                            Spacer(minLength: 10)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(item.record.startedAt, format: .dateTime.year().month().day().hour().minute())
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(LTATheme.textPrimary)
                                Text("완료 · \(item.record.finishedAt, format: .dateTime.hour().minute().second())")
                                    .font(.caption)
                                    .foregroundStyle(LTATheme.textSecondary)
                            }
                        }

                        Divider().overlay(LTATheme.border)
                        detailActions(for: item)
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    historyMetric(title: "Target RPS", value: targetRPSLabel(item.record.targetRPS), detail: "부하 단계", icon: "gauge.with.dots.needle.bottom.50percent", tint: LTATheme.actualRPS)
                    historyMetric(title: "Actual RPS 최대", value: metricText(item.record.maxActualRPS), detail: "k6", icon: "speedometer", tint: LTATheme.cyan)
                    historyMetric(title: "p95 최대", value: metricText(item.record.maxP95Milliseconds, suffix: " ms"), detail: "Latency", icon: "clock", tint: LTATheme.p95)
                    historyMetric(title: "p99 최대", value: metricText(item.record.maxP99Milliseconds, suffix: " ms"), detail: "Tail", icon: "waveform.path.ecg", tint: LTATheme.p99)
                    historyMetric(title: "오류율 최대", value: metricText(item.record.maxErrorRatePercent, suffix: "%"), detail: "k6", icon: "xmark.octagon", tint: LTATheme.critical)
                    historyMetric(title: "자동 분석", value: findingText(item.record), detail: "Finding", icon: "stethoscope", tint: item.record.requiresReview ? LTATheme.warning : LTATheme.success)
                }

                AppCard {
                    VStack(alignment: .leading, spacing: 13) {
                        AppSectionHeader(
                            title: "기록 메모",
                            subtitle: "표시용 메타데이터입니다. 측정값과 분석 결과는 변경되지 않습니다.",
                            icon: "note.text"
                        )
                        if item.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("메모가 없습니다.")
                                .font(.callout)
                                .foregroundStyle(LTATheme.textSecondary)
                        } else {
                            Text(item.notes)
                                .font(.callout)
                                .foregroundStyle(LTATheme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }

                AppCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            AppSectionHeader(
                                title: "실행 정보",
                                subtitle: "실행 시점에 저장된 요약 정보입니다.",
                                icon: "info.circle"
                            )
                            Spacer()
                            if item.record.springMetricsAvailable {
                                AppBadge(text: "Spring Metrics 수집됨", tone: .success, icon: "server.rack")
                            } else {
                                AppBadge(text: "k6 결과만 있음", tone: .neutral, icon: "bolt")
                            }
                        }
                        Divider().overlay(LTATheme.border)
                        infoRow(label: "실행 시간", value: durationText(from: item.record.startedAt, to: item.record.finishedAt))
                        infoRow(label: "결과 폴더", value: item.directoryURL.path, monospaced: true)
                        infoRow(label: "Finding", value: "\(item.record.findingCount)개 · Critical \(item.record.criticalFindingCount)개")
                    }
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func detailActions(for item: LoadTestHistoryItem) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                primaryOpenButton(item)
                reportButton(item, name: "report.html", title: "HTML", icon: "globe")
                reportButton(item, name: "report.md", title: "Markdown", icon: "doc.plaintext")
                folderButton(item)
                Spacer(minLength: 8)
                editButton(item)
                deleteButton(item)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    primaryOpenButton(item)
                    editButton(item)
                    deleteButton(item)
                }
                HStack(spacing: 8) {
                    reportButton(item, name: "report.html", title: "HTML", icon: "globe")
                    reportButton(item, name: "report.md", title: "Markdown", icon: "doc.plaintext")
                    folderButton(item)
                }
            }
        }
    }

    private func primaryOpenButton(_ item: LoadTestHistoryItem) -> some View {
        Button {
            open(item)
        } label: {
            Label("결과 보기", systemImage: "chart.xyaxis.line")
        }
        .buttonStyle(PrimaryActionButtonStyle())
        .keyboardShortcut(.defaultAction)
        .accessibilityHint("선택한 실행의 전체 분석 화면을 엽니다.")
    }

    private func reportButton(_ item: LoadTestHistoryItem, name: String, title: String, icon: String) -> some View {
        return Button {
            if let url = validatedArtifactURL(named: name, for: item) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            Label(title, systemImage: icon)
        }
        .buttonStyle(SecondaryActionButtonStyle())
        .disabled(validatedArtifactURL(named: name, for: item) == nil)
        .help(validatedArtifactURL(named: name, for: item) == nil ? "\(name)을 안전하게 열 수 없습니다" : "\(title) 보고서 열기")
    }

    private func folderButton(_ item: LoadTestHistoryItem) -> some View {
        Button {
            if let url = validatedDirectoryURL(for: item) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            Label("폴더", systemImage: "folder")
        }
        .buttonStyle(SecondaryActionButtonStyle())
        .disabled(validatedDirectoryURL(for: item) == nil)
        .help("결과 폴더 열기")
    }

    private func editButton(_ item: LoadTestHistoryItem) -> some View {
        Button {
            editingItem = item
        } label: {
            Image(systemName: "pencil")
                .frame(width: 28, height: 28)
        }
        .buttonStyle(SecondaryActionButtonStyle())
        .disabled(model.isRunning || validatedDirectoryURL(for: item) == nil)
        .help("제목 및 메모 수정")
        .accessibilityLabel("제목 및 메모 수정")
    }

    private func deleteButton(_ item: LoadTestHistoryItem) -> some View {
        Button(role: .destructive) {
            requestDelete(item)
        } label: {
            Image(systemName: "trash")
                .frame(width: 28, height: 28)
        }
        .buttonStyle(SecondaryActionButtonStyle(tone: .critical))
        .disabled(model.isRunning || validatedDirectoryURL(for: item) == nil)
        .help("기록을 휴지통으로 이동")
        .accessibilityLabel("기록을 휴지통으로 이동")
    }

    private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(LTATheme.accent)
            Text("부하테스트 기록을 불러오는 중입니다…")
                .font(.callout.weight(.semibold))
                .foregroundStyle(LTATheme.textPrimary)
            Text(model.historyRootURL.path)
                .font(.caption.monospaced())
                .foregroundStyle(LTATheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: model.historyMessage == nil ? "clock.arrow.circlepath" : "exclamationmark.triangle")
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(model.historyMessage == nil ? LTATheme.accent : LTATheme.warning)
                .frame(width: 76, height: 76)
                .background((model.historyMessage == nil ? LTATheme.accent : LTATheme.warning).opacity(0.11), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

            Text(model.historyMessage == nil ? "아직 저장된 기록이 없습니다" : "기록을 불러오지 못했습니다")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(LTATheme.textPrimary)
            Text(model.historyMessage ?? "부하테스트를 실행하면 결과가 이곳에 최신순으로 표시됩니다.")
                .font(.callout)
                .foregroundStyle(LTATheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 500)
            HStack(spacing: 8) {
                Button("새로고침", action: model.refreshHistory)
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(model.isLoadingHistory || model.isRunning)
                Button("결과 폴더 열기") {
                    NSWorkspace.shared.open(model.historyRootURL)
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(!model.resultDestinationIsValid || !directoryExists(model.historyRootURL))
            }
        }
        .padding(44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func historyMetric(title: String, value: String, detail: String, icon: String, tint: Color) -> some View {
        AppMetricCard(title: title, value: value, detail: detail, icon: icon, tint: tint)
    }

    private func infoRow(label: String, value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LTATheme.textSecondary)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(monospaced ? .caption.monospaced() : .callout)
                .foregroundStyle(LTATheme.textPrimary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func selectFirstItemIfNeeded() {
        guard !model.historyItems.isEmpty else {
            selectedID = nil
            return
        }
        if let selectedID, model.historyItems.contains(where: { $0.id == selectedID }) { return }
        selectedID = filteredItems.first?.id ?? model.historyItems.first?.id
    }

    private func open(_ item: LoadTestHistoryItem) {
        selectedID = item.id
        model.openHistory(item)
    }

    private func requestDelete(_ item: LoadTestHistoryItem) {
        guard !model.isRunning else { return }
        pendingDelete = item
        isDeleteConfirmationPresented = true
    }

    private func validatedArtifactURL(named name: String, for item: LoadTestHistoryItem) -> URL? {
        try? LoadTestHistoryStore().validatedArtifactURL(
            named: name,
            for: item,
            rootURL: model.historyRootURL
        )
    }

    private func validatedDirectoryURL(for item: LoadTestHistoryItem) -> URL? {
        try? LoadTestHistoryStore().validatedRunDirectoryURL(
            for: item,
            rootURL: model.historyRootURL
        )
    }

    private func directoryExists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private func targetRPSLabel(_ values: [Int]) -> String {
        guard let first = values.first, let last = values.last else { return "RPS N/A" }
        if values.count == 1 { return "\(first) RPS" }
        return "\(first)–\(last) RPS"
    }

    private func metricText(_ value: Double?, suffix: String = "") -> String {
        guard let value, value.isFinite else { return "N/A" }
        return String(format: "%.1f", value) + suffix
    }

    private func findingText(_ record: LoadTestRunRecord) -> String {
        if record.findingCount > 0 { return "\(record.findingCount)개" }
        return record.requiresReview ? "경고 있음" : "없음"
    }

    private func durationText(from start: Date, to end: Date) -> String {
        let seconds = max(0, end.timeIntervalSince(start))
        if seconds < 60 { return String(format: "%.0f초", seconds) }
        return String(format: "%.0f분 %.0f초", floor(seconds / 60), seconds.truncatingRemainder(dividingBy: 60))
    }

    private var historyMessageTone: LTATone {
        historyMessageIsWarning ? .warning : .info
    }

    private var historyMessageIsWarning: Bool {
        guard let message = model.historyMessage else { return false }
        return message.contains("못") || message.contains("제외") || message.contains("유효한")
    }
}

private struct HistoryMetadataEditor: View {
    let item: LoadTestHistoryItem
    let onSave: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var notes: String

    init(item: LoadTestHistoryItem, onSave: @escaping (String, String) -> Void) {
        self.item = item
        self.onSave = onSave
        _title = State(initialValue: item.title)
        _notes = State(initialValue: item.notes)
    }

    private var canSave: Bool {
        title.count <= 120 && notes.count <= 4_000
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("기록 정리")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(LTATheme.textPrimary)
                    Text(item.record.runID)
                        .font(.caption.monospaced())
                        .foregroundStyle(LTATheme.textSecondary)
                }
                Spacer()
                Button("닫기") { dismiss() }
                    .buttonStyle(.borderless)
            }

            Divider().overlay(LTATheme.border)

            VStack(alignment: .leading, spacing: 7) {
                Text("표시 제목")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LTATheme.textSecondary)
                TextField("예: 경매 API 피크 부하", text: $title)
                    .appInputChrome()
                    .accessibilityLabel("기록 표시 제목")
                Text("비워두면 Run ID가 제목으로 표시됩니다. · \(title.count)/120")
                    .font(.caption)
                    .foregroundStyle(title.count <= 120 ? LTATheme.textSecondary : LTATheme.criticalForeground)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("메모")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LTATheme.textSecondary)
                TextEditor(text: $notes)
                    .font(.callout)
                    .foregroundStyle(LTATheme.textPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(9)
                    .frame(minHeight: 120)
                    .background(LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(LTATheme.border, lineWidth: 1)
                    }
                    .accessibilityLabel("기록 메모")
                Text("\(notes.count)/4,000")
                    .font(.caption)
                    .foregroundStyle(notes.count <= 4_000 ? LTATheme.textSecondary : LTATheme.criticalForeground)
            }

            Label("측정값, Spring Metrics, 분석 결과는 변경되지 않습니다.", systemImage: "lock.fill")
                .font(.caption)
                .foregroundStyle(LTATheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("취소") { dismiss() }
                    .buttonStyle(SecondaryActionButtonStyle())
                Button("저장") {
                    onSave(title.trimmingCharacters(in: .whitespacesAndNewlines), notes.trimmingCharacters(in: .whitespacesAndNewlines))
                    dismiss()
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(LTATheme.surface)
    }
}
