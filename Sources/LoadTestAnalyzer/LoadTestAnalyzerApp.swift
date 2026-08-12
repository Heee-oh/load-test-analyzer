import SwiftUI

@main
struct LoadTestAnalyzerApp: App {
    var body: some Scene {
        WindowGroup("Load Test Analyzer") {
            LoadTestAnalyzerRootView()
                .frame(minWidth: 1_180, minHeight: 760)
        }
        .defaultSize(width: 1_480, height: 920)
    }
}

struct LoadTestAnalyzerRootView: View {
    @StateObject private var model = LoadTestAnalyzerViewModel()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Group {
                switch model.selectedTab {
                case .newTest:
                    NewTestView(model: model)
                case .results:
                    LoadTestResultsView(
                        result: model.result,
                        resultDirectoryURL: model.currentRunDirectoryURL,
                        onCreateNewTest: { model.selectedTab = .newTest }
                    )
                case .history:
                    LoadTestHistoryView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(LTATheme.pageGradient)
        .tint(LTATheme.accent)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [LTATheme.accentBright, LTATheme.purple],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 42, height: 42)
                .shadow(color: LTATheme.accent.opacity(0.35), radius: 10, y: 5)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("LOAD TEST")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(.white.opacity(0.52))
                    Text("Analyzer")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 28)

            Text("WORKSPACE")
                .font(.system(size: 10, weight: .bold))
                .tracking(1.25)
                .foregroundStyle(.white.opacity(0.58))
                .padding(.horizontal, 20)
                .padding(.bottom, 9)

            sidebarButton(
                title: "테스트 구성",
                subtitle: "시나리오와 메트릭",
                icon: "slider.horizontal.3",
                tab: .newTest,
                shortcut: "1"
            )
            sidebarButton(
                title: "분석 결과",
                subtitle: model.result == nil ? "실행 결과 없음" : (model.isRunning ? "이전 실행 결과" : "최근 실행 준비됨"),
                icon: "chart.xyaxis.line",
                tab: .results,
                shortcut: "2",
                showsIndicator: model.result != nil
            )
            sidebarButton(
                title: "부하테스트 기록",
                subtitle: model.historyItems.isEmpty ? "저장된 실행 찾아보기" : "\(model.historyItems.count)개 실행 기록",
                icon: "clock.arrow.circlepath",
                tab: .history,
                shortcut: "3",
                showsIndicator: !model.historyItems.isEmpty
            )

            Spacer(minLength: 20)

            if model.isRunning {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        AppBadge(text: "실행 중", tone: .success, icon: "dot.radiowaves.left.and.right")
                        Spacer()
                        Text("\(Int(model.progress * 100))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    ProgressView(value: model.progress)
                        .tint(LTATheme.accentBright)
                        .accessibilityLabel("부하 테스트 진행률")
                        .accessibilityValue("\(Int(model.progress * 100)) 퍼센트")
                    Text(model.statusMessage ?? "테스트를 준비하고 있습니다")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.56))
                        .lineLimit(2)
                }
                .padding(14)
                .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(.white.opacity(0.08), lineWidth: 1)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }

            HStack(spacing: 9) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(LTATheme.success)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Local-first")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.82))
                    Text("외부 분석 API 없음")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.58))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.16))
        }
        .frame(minWidth: 224, maxWidth: 224)
        .fixedSize(horizontal: true, vertical: false)
        .background(LTATheme.sidebar)
    }

    private func sidebarButton(
        title: String,
        subtitle: String,
        icon: String,
        tab: LoadTestAnalyzerViewModel.Tab,
        shortcut: KeyEquivalent,
        showsIndicator: Bool = false
    ) -> some View {
        let selected = model.selectedTab == tab
        return Button {
            model.selectedTab = tab
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? .white : .white.opacity(0.58))
                    .frame(width: 34, height: 34)
                    .background(selected ? LTATheme.accent.opacity(0.9) : .white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? .white : .white.opacity(0.72))
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(selected ? 0.68 : 0.54))
                        .lineLimit(1)
                }
                Spacer()
                if showsIndicator {
                    Circle()
                        .fill(LTATheme.success)
                        .frame(width: 7, height: 7)
                        .shadow(color: LTATheme.success.opacity(0.6), radius: 4)
                        .accessibilityLabel("결과 있음")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .background(selected ? .white.opacity(0.085) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? .white.opacity(0.10) : .clear, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut, modifiers: .command)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(selected ? "선택됨" : (showsIndicator ? "실행 결과 있음" : ""))
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }
}
