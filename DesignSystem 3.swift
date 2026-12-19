import SwiftUI
import UIKit

enum AppThemeMode: String, CaseIterable, Identifiable {
    case system = "Системная"
    case light = "Светлая"
    case dark = "Тёмная"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AppAccentPreset: String, CaseIterable, Identifiable {
    case emerald = "Изумруд"
    case cyan = "Бирюза"
    case violet = "Фиолет"
    case amber = "Янтарь"

    var id: String { rawValue }

    static var current: AppAccentPreset {
        let raw = UserDefaults.standard.string(forKey: "app.accent.preset") ?? AppAccentPreset.emerald.rawValue
        return AppAccentPreset(rawValue: raw) ?? .emerald
    }

    var color: Color {
        switch self {
        case .emerald: return Color(red: 0.20, green: 0.82, blue: 0.58)
        case .cyan: return Color(red: 0.16, green: 0.75, blue: 0.94)
        case .violet: return Color(red: 0.58, green: 0.44, blue: 0.98)
        case .amber: return Color(red: 0.96, green: 0.68, blue: 0.20)
        }
    }
}

enum RitmTheme {
    static let background = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.03, green: 0.035, blue: 0.05, alpha: 1)
            : UIColor(red: 0.94, green: 0.955, blue: 0.98, alpha: 1)
    })

    static let cardFill = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.09, green: 0.10, blue: 0.13, alpha: 0.46)
            : UIColor.white.withAlphaComponent(0.42)
    })

    static let subtleFill = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.075)
            : UIColor.black.withAlphaComponent(0.045)
    })

    static let borderStroke = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.24)
            : UIColor.white.withAlphaComponent(0.88)
    })

    static let textPrimary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .white
            : UIColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1)
    })

    static let textSecondary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.68)
            : UIColor.black.withAlphaComponent(0.58)
    })

    static let textTertiary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.42)
            : UIColor.black.withAlphaComponent(0.36)
    })

    static var accent: Color {
        AppAccentPreset.current.color
    }

    static let recoveryGreen = Color(red: 0.22, green: 0.84, blue: 0.56)
    static let recoveryYellow = Color(red: 0.96, green: 0.72, blue: 0.20)
    static let recoveryRed = Color(red: 0.95, green: 0.30, blue: 0.38)
    static let strainBlue = Color(red: 0.24, green: 0.60, blue: 0.98)
    static let sleepIndigo = Color(red: 0.55, green: 0.44, blue: 0.96)

    static func recoveryColor(for score: Int?) -> Color {
        guard let score else { return textSecondary }
        if score >= 67 { return recoveryGreen }
        if score >= 34 { return recoveryYellow }
        return recoveryRed
    }
}

extension Font {
    static func ritm(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

enum Haptics {
    private static let lightGen = UIImpactFeedbackGenerator(style: .light)
    private static let softGen = UIImpactFeedbackGenerator(style: .soft)
    private static let selectionGen = UISelectionFeedbackGenerator()

    static func light() {
        lightGen.impactOccurred()
    }

    static func soft() {
        softGen.impactOccurred()
    }

    static func selectionChanged() {
        selectionGen.selectionChanged()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

struct AuroraBackground: View {
    var tint: Color = RitmTheme.accent

    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private func blob(_ color: Color, size: CGFloat, opacity: Double) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
    }

    var body: some View {
        let k: Double = colorScheme == .dark ? 1.0 : 0.78

        ZStack {
            RitmTheme.background

            blob(tint, size: 520, opacity: 0.34 * k)
                .offset(x: drift ? -60 : -130, y: drift ? -290 : -220)

            blob(RitmTheme.strainBlue, size: 480, opacity: 0.24 * k)
                .offset(x: drift ? 150 : 90, y: drift ? -55 : -130)

            blob(RitmTheme.sleepIndigo, size: 540, opacity: 0.22 * k)
                .offset(x: drift ? -30 : -105, y: drift ? 320 : 260)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.easeInOut(duration: 1.0), value: tint)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 18).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
    }
}

struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 24
    var tint: Color? = nil
    var interactive: Bool = false
    var useMaterial: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        let glow = tint ?? Color.white
        let topGlowOpacity: Double = tint == nil ? (isDark ? 0.08 : 0.26) : (isDark ? 0.16 : 0.14)
        let rimTop = isDark ? Color.white.opacity(0.38) : Color.white.opacity(0.95)
        let rimBottom = (tint ?? Color.white).opacity(isDark ? 0.14 : 0.28)

        content
            .background {
                ZStack {
                    shape.fill(RitmTheme.cardFill)

                    if useMaterial {
                        shape.fill(.ultraThinMaterial)
                            .opacity(isDark ? 0.65 : 0.72)
                    }

                    if tint != nil {
                        shape.fill(
                            LinearGradient(
                                colors: [glow.opacity(topGlowOpacity), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: rimTop, location: 0.0),
                            .init(color: RitmTheme.borderStroke.opacity(0.42), location: 0.5),
                            .init(color: rimBottom, location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: interactive ? 1.0 : 0.9
                )
            }
    }
}

extension View {
    func glassSurface(
        cornerRadius: CGFloat = 24,
        tint: Color? = nil,
        interactive: Bool = false,
        material: Bool = false
    ) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius, tint: tint, interactive: interactive, useMaterial: material))
    }
}

struct LiquidGlassCard<Content: View>: View {
    var tint: Color? = nil
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 16
    var useMaterial: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: cornerRadius, tint: tint, material: useMaterial)
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.82), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

struct GlassIconButton: View {
    let systemName: String
    var tint: Color? = nil
    var isSpinning: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RitmTheme.textPrimary)
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .animation(
                    isSpinning ? .linear(duration: 1).repeatForever(autoreverses: false) : .default,
                    value: isSpinning
                )
                .frame(width: 42, height: 42)
                .glassSurface(cornerRadius: 21, tint: tint, interactive: true, material: true)
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
    }
}

struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .onAppear {
                guard !shown else { return }
                withAnimation(.easeOut(duration: 0.22).delay(Double(min(index, 4)) * 0.02)) {
                    shown = true
                }
            }
    }
}

extension View {
    func staggeredAppear(_ index: Int) -> some View {
        modifier(StaggeredAppear(index: index))
    }
}

struct SkeletonLine: View {
    var width: CGFloat? = nil
    @State private var pulse = false

    var body: some View {
        Capsule()
            .fill(RitmTheme.textPrimary.opacity(pulse ? 0.16 : 0.07))
            .frame(width: width, height: 10)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
    }
}

struct SkeletonCard: View {
    var body: some View {
        LiquidGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SkeletonLine(width: 140)
                SkeletonLine()
                SkeletonLine(width: 210)
            }
        }
    }
}

struct TypingDots: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = max(0, sin(t * 4 - Double(i) * 0.7))
                    Circle()
                        .fill(RitmTheme.textPrimary.opacity(0.3 + 0.55 * wave))
                        .frame(width: 6, height: 6)
                        .offset(y: -2 * wave)
                }
            }
        }
    }
}

struct ProgressRing: View {
    let title: String
    let valueText: String
    let subtitle: String
    let progress: Double?
    let color: Color

    @State private var shown: Double = 0

    private func clamp(_ value: Double?) -> Double {
        guard let value else { return 0 }
        return min(max(value, 0.0), 1.0)
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(RitmTheme.subtleFill, lineWidth: 8.5)

                if progress != nil {
                    Circle()
                        .trim(from: 0, to: shown)
                        .stroke(
                            AngularGradient(
                                colors: [color.opacity(0.45), color],
                                center: .center,
                                startAngle: .degrees(0),
                                endAngle: .degrees(360)
                            ),
                            style: StrokeStyle(lineWidth: 8.5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }

                VStack(spacing: 1) {
                    Text(valueText)
                        .font(.ritm(progress == nil ? 13 : 19, .bold).monospacedDigit())
                        .foregroundStyle(RitmTheme.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(subtitle)
                        .font(.ritm(10, .medium))
                        .foregroundStyle(RitmTheme.textSecondary)
                }
            }
            .frame(width: 86, height: 86)

            Text(title)
                .font(.ritm(12, .semibold))
                .foregroundStyle(RitmTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(.easeOut(duration: 0.6)) {
                shown = clamp(progress)
            }
        }
        .onChange(of: progress) { _, newValue in
            withAnimation(.easeOut(duration: 0.4)) {
                shown = clamp(newValue)
            }
        }
    }
}

struct RangeIndicatorPill: View {
    let value: Double?
    let minVal: Double?
    let maxVal: Double?
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(RitmTheme.subtleFill)

                Capsule()
                    .fill(color.opacity(0.24))
                    .frame(height: geo.size.height * 0.5)
                    .offset(y: -geo.size.height * 0.25)

                if let val = value, let min = minVal, let max = maxVal, max > min {
                    let span = max - min
                    let extendedMin = min - span * 0.5
                    let extendedMax = max + span * 0.5
                    let norm = Swift.min(Swift.max((val - extendedMin) / (extendedMax - extendedMin), 0.08), 0.92)

                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                        .offset(y: -geo.size.height * norm + 3.5)
                }
            }
        }
        .frame(width: 7, height: 42)
    }
}

enum MarkdownLite {
    static func render(_ raw: String) -> AttributedString {
        var lines: [String] = []
        for line in raw.components(separatedBy: "\n") {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if trimmedLine.hasPrefix("### ") {
                lines.append("**" + String(trimmedLine.dropFirst(4)) + "**")
            } else if trimmedLine.hasPrefix("## ") {
                lines.append("**" + String(trimmedLine.dropFirst(3)) + "**")
            } else if trimmedLine.hasPrefix("# ") {
                lines.append("**" + String(trimmedLine.dropFirst(2)) + "**")
            } else if trimmedLine.hasPrefix("* ") || trimmedLine.hasPrefix("- ") {
                let indent = String(line.prefix(while: { $0 == " " }))
                lines.append(indent + "• " + String(trimmedLine.dropFirst(2)))
            } else {
                lines.append(line)
            }
        }
        let text = lines.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let parsed = try? AttributedString(markdown: text, options: options) {
            return parsed
        }
        return AttributedString(text)
    }
}

extension SleepStage {
    var color: Color {
        switch self {
        case .awake: return Color(red: 0.98, green: 0.55, blue: 0.40)
        case .rem: return Color(red: 0.30, green: 0.78, blue: 0.98)
        case .core: return Color(red: 0.55, green: 0.55, blue: 0.98)
        case .deep: return Color(red: 0.38, green: 0.27, blue: 0.80)
        }
    }

    var title: String {
        switch self {
        case .awake: return "Бодрствование"
        case .rem: return "REM (быстрый)"
        case .core: return "Базовый (лёгкий)"
        case .deep: return "Глубокий"
        }
    }

    var normalShare: ClosedRange<Double>? {
        switch self {
        case .deep: return 0.13...0.23
        case .rem: return 0.20...0.25
        case .core: return 0.45...0.55
        case .awake: return nil
        }
    }
}
