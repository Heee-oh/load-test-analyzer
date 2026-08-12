import AppKit
import SwiftUI

enum LTATone {
    case neutral
    case info
    case success
    case warning
    case critical

    var color: Color {
        switch self {
        case .neutral: LTATheme.textSecondary
        case .info: LTATheme.accent
        case .success: LTATheme.success
        case .warning: LTATheme.warning
        case .critical: LTATheme.critical
        }
    }

    var foregroundColor: Color {
        switch self {
        case .neutral: LTATheme.textSecondary
        case .info: LTATheme.infoForeground
        case .success: LTATheme.successForeground
        case .warning: LTATheme.warningForeground
        case .critical: LTATheme.criticalForeground
        }
    }

    var icon: String {
        switch self {
        case .neutral: "circle.fill"
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "xmark.octagon.fill"
        }
    }
}

enum LTATheme {
    static let canvas = adaptive(light: 0xF3F6FA, dark: 0x090E17)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x111925)
    static let surfaceRaised = adaptive(light: 0xFFFFFF, dark: 0x172131)
    static let surfaceMuted = adaptive(light: 0xF7F9FC, dark: 0x182232)
    static let border = adaptive(light: 0xDDE4EE, dark: 0x29364A)
    static let borderStrong = adaptive(light: 0xC8D2DF, dark: 0x3A4961)
    static let textPrimary = adaptive(light: 0x132033, dark: 0xF4F7FB)
    static let textSecondary = adaptive(light: 0x5C6C82, dark: 0xAAB7C9)
    static let sidebar = Color(red: 0.035, green: 0.059, blue: 0.102)
    static let sidebarRaised = Color(red: 0.065, green: 0.096, blue: 0.157)
    static let accent = Color(red: 0.220, green: 0.405, blue: 0.905)
    static let accentBright = Color(red: 0.365, green: 0.596, blue: 1.000)
    static let accentDeep = Color(red: 0.135, green: 0.285, blue: 0.720)
    static let success = Color(red: 0.105, green: 0.690, blue: 0.420)
    static let warning = Color(red: 0.949, green: 0.580, blue: 0.110)
    static let critical = Color(red: 0.933, green: 0.235, blue: 0.260)
    static let purple = Color(red: 0.545, green: 0.420, blue: 0.980)
    static let teal = Color(red: 0.055, green: 0.650, blue: 0.610)
    static let cyan = Color(red: 0.020, green: 0.590, blue: 0.760)
    static let pink = Color(red: 0.850, green: 0.230, blue: 0.550)
    static let orange = Color(red: 0.960, green: 0.365, blue: 0.165)
    static let infoForeground = adaptive(light: 0x234FB8, dark: 0x8AADFF)
    static let successForeground = adaptive(light: 0x087444, dark: 0x69E3A9)
    static let warningForeground = adaptive(light: 0x8A4A00, dark: 0xFFC46A)
    static let criticalForeground = adaptive(light: 0xB4232C, dark: 0xFF858A)

    static let actualRPS = accent
    static let p95 = teal
    static let p99 = purple
    static let processCPU = critical
    static let systemCPU = warning
    static let heap = success
    static let gcPause = pink
    static let hikari = cyan
    static let hikariPending = orange
    static let tomcat = purple

    static let pageGradient = LinearGradient(
        colors: [canvas, canvas, accent.opacity(0.035)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func seriesColor(_ name: String) -> Color {
        let normalized = name.lowercased()
        if normalized.contains("server") && normalized.contains("rps") { return cyan }
        if normalized.contains("actual") || normalized.contains("rps") { return actualRPS }
        if normalized.contains("p95") { return p95 }
        if normalized.contains("p99") { return p99 }
        if normalized.contains("system") { return systemCPU }
        if normalized.contains("process") || normalized.contains("cpu") { return processCPU }
        if normalized.contains("heap") { return heap }
        if normalized.contains("gc") { return gcPause }
        if normalized.contains("pending") { return hikariPending }
        if normalized.contains("hikari") || normalized.contains("active") { return hikari }
        if normalized.contains("tomcat") || normalized.contains("busy") { return tomcat }
        return accent
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let usesDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return nsColor(hex: usesDark ? dark : light)
        })
    }

    private static func nsColor(hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

struct AppCard<Content: View>: View {
    var padding: CGFloat = 20
    var elevated = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(elevated ? LTATheme.surfaceRaised : LTATheme.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(LTATheme.border, lineWidth: 1)
            }
            .shadow(color: .black.opacity(elevated ? 0.08 : 0.035), radius: elevated ? 18 : 8, y: elevated ? 8 : 3)
    }
}

struct AppSectionHeader: View {
    let title: String
    let subtitle: String
    var eyebrow: String? = nil
    var icon: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LTATheme.accent)
                    .frame(width: 34, height: 34)
                    .background(LTATheme.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let eyebrow {
                    Text(eyebrow.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(LTATheme.accent)
                }
                Text(title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LTATheme.textPrimary)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(LTATheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
        }
    }
}

struct AppBadge: View {
    let text: String
    var tone: LTATone = .neutral
    var icon: String? = nil

    var body: some View {
        Label(text, systemImage: icon ?? tone.icon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tone.foregroundColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tone.color.opacity(0.11), in: Capsule())
            .overlay { Capsule().stroke(tone.color.opacity(0.22), lineWidth: 1) }
    }
}

struct AppInfoButton: View {
    let title: String
    let message: String

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LTATheme.infoForeground)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(message)
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(LTATheme.textPrimary)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(LTATheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(width: 330, alignment: .leading)
            .background(LTATheme.surface)
        }
        .accessibilityLabel("\(title) 설명")
        .accessibilityHint("마우스를 올리거나 버튼을 눌러 설명을 확인합니다.")
    }
}

struct AppMetricCard: View {
    let title: String
    let value: String
    var detail: String? = nil
    let icon: String
    var tint: Color = LTATheme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Spacer()
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(LTATheme.textSecondary)
                }
            }
            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(LTATheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(LTATheme.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .padding(16)
        .background(LTATheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(LTATheme.border, lineWidth: 1)
        }
    }
}

struct PrimaryActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(minHeight: 40)
            .background(
                LinearGradient(
                    colors: [LTATheme.accent, LTATheme.accentDeep],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .shadow(color: LTATheme.accent.opacity(configuration.isPressed ? 0.12 : 0.25), radius: 10, y: 5)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? (configuration.isPressed ? 0.9 : 1) : 0.42)
    }
}

struct SecondaryActionButtonStyle: ButtonStyle {
    var tone: LTATone? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tone?.foregroundColor ?? LTATheme.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(
                tone?.color.opacity(0.08) ?? LTATheme.surfaceMuted,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(tone?.color.opacity(0.28) ?? LTATheme.border, lineWidth: 1)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.42)
    }
}

extension View {
    func appInputChrome() -> some View {
        modifier(AppInputChromeModifier())
    }
}

private struct AppInputChromeModifier: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .focused($isFocused)
            .padding(.horizontal, 11)
            .frame(minHeight: 36)
            .background(LTATheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isFocused ? LTATheme.accent : LTATheme.border, lineWidth: isFocused ? 1.5 : 1)
            }
            .shadow(color: isFocused ? LTATheme.accent.opacity(0.16) : .clear, radius: 5)
    }
}
