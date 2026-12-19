import WidgetKit
import SwiftUI

struct SportTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: SportWidgetSnapshot
}

struct SportWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> SportTimelineEntry {
        SportTimelineEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (SportTimelineEntry) -> Void) {
        completion(SportTimelineEntry(date: Date(), snapshot: WidgetSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SportTimelineEntry>) -> Void) {
        let snap = WidgetSnapshotStore.load()
        let now = Date()
        let entry = SportTimelineEntry(date: now, snapshot: snap)
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }
}

private enum WidgetPalette {
    static let bgTop = Color(red: 0.06, green: 0.08, blue: 0.12)
    static let bgBottom = Color(red: 0.03, green: 0.04, blue: 0.07)
    static let cardFill = Color.white.opacity(0.06)
    static let border = Color.white.opacity(0.10)
    static let accent = Color(red: 0.22, green: 0.88, blue: 0.66)
    static let strain = Color(red: 0.25, green: 0.62, blue: 1.0)
    static let sleep = Color(red: 0.48, green: 0.44, blue: 0.98)
    static let warn = Color(red: 0.98, green: 0.74, blue: 0.22)
    static let danger = Color(red: 0.96, green: 0.34, blue: 0.40)

    static var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [bgTop, bgBottom],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func recoveryColor(_ value: Int?) -> Color {
        guard let v = value else { return .secondary }
        if v >= 67 { return accent }
        if v >= 40 { return warn }
        return danger
    }

    static func stressColor(_ score: Int?) -> Color {
        guard let s = score else { return strain }
        if s <= 25 { return accent }
        if s <= 50 { return strain }
        if s <= 75 { return warn }
        return danger
    }
}

private struct WidgetSurface<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .containerBackground(for: .widget) {
                WidgetPalette.backgroundGradient
            }
    }
}

// MARK: - 1. Виджет связи с AI-коучем

struct AICoachWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SportTimelineEntry

    private var snap: SportWidgetSnapshot { entry.snapshot }

    var body: some View {
        let recText = snap.recovery.map { "\($0)%" } ?? "—"
        let stressText = snap.stressScore.map { "\($0)/100" } ?? "—"

        return WidgetSurface {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(WidgetPalette.accent)
                        Text("AI-КОУЧ")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(WidgetPalette.accent)
                        Spacer()
                    }

                    Text(snap.coachHookTitle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)

                    Spacer(minLength: 2)

                    HStack(spacing: 5) {
                        pill("Восст. \(recText)", color: WidgetPalette.recoveryColor(snap.recovery))
                        pill("Стресс \(stressText)", color: WidgetPalette.stressColor(snap.stressScore))
                    }

                    Text("Открыть чат →")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(WidgetPalette.accent)
                }
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(WidgetPalette.accent)
                            Text("AI-КОУЧ · \(snap.coachModelBadge.uppercased())")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(WidgetPalette.accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }

                        Text(snap.coachHookTitle)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)

                        Text("Отбой: \(snap.recommendedBedtimeText) · Серия: \(snap.streakDays) дн.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.68))

                        Spacer()

                        Text("Спросить сейчас →")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(WidgetPalette.accent)
                            .clipShape(Capsule())
                    }

                    VStack(spacing: 8) {
                        statTile(title: "Восстановление", value: recText, color: WidgetPalette.recoveryColor(snap.recovery))
                        statTile(title: "Стресс", value: stressText, color: WidgetPalette.stressColor(snap.stressScore))
                    }
                    .frame(width: 112)
                }
            }
        }
        .widgetURL(WidgetDeepLink.coachURL(prompt: snap.coachHookPrompt))
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.16))
            .clipShape(Capsule())
    }

    private func statTile(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
            Text(value)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(color)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(WidgetPalette.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct AICoachWidget: Widget {
    let kind = "AICoachWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SportWidgetProvider()) { entry in
            AICoachWidgetView(entry: entry)
        }
        .configurationDisplayName("AI-Коуч")
        .description("Быстрый переход к AI-коучу с контекстом дня, сна и стресса.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - 2. Кольца и полосы дня (Bevel / Athlytic)

struct DayRingsAndBarsWidgetView: View {
    let entry: SportTimelineEntry
    private var snap: SportWidgetSnapshot { entry.snapshot }

    var body: some View {
        let recVal = snap.recovery
        let recColor = WidgetPalette.recoveryColor(recVal)
        let strainVal = snap.strain
        let sleepVal = snap.sleepHours

        return WidgetSurface {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ringItem(
                        title: "Восст.",
                        value: recVal.map { "\($0)%" } ?? "—",
                        progress: recVal.map { Double($0) / 100.0 } ?? 0,
                        color: recColor
                    )
                    ringItem(
                        title: "Нагрузка",
                        value: strainVal.map { String(format: "%.1f", $0) } ?? "—",
                        progress: strainVal.map { min(1.0, $0 / 21.0) } ?? 0,
                        color: WidgetPalette.strain
                    )
                    ringItem(
                        title: "Сон",
                        value: sleepVal.map { String(format: "%.1fч", $0) } ?? "—",
                        progress: sleepVal.map { min(1.0, $0 / 8.0) } ?? 0,
                        color: WidgetPalette.sleep
                    )
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(snap.miniGoalTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer()
                        Text("Отбой \(snap.recommendedBedtimeText)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(WidgetPalette.sleep)
                            .lineLimit(1)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.10)).frame(height: 6)
                            Capsule()
                                .fill(recColor)
                                .frame(width: max(8, geo.size.width * min(1, max(0, snap.miniGoalProgress))), height: 6)
                        }
                    }
                    .frame(height: 6)
                }
                .padding(8)
                .background(WidgetPalette.cardFill)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func ringItem(title: String, value: String, progress: Double, color: Color) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.18), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: min(1, max(0, progress)))
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(value)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
            }
            .frame(width: 54, height: 54)

            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

struct DayRingsWidget: Widget {
    let kind = "DayRingsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SportWidgetProvider()) { entry in
            DayRingsAndBarsWidgetView(entry: entry)
        }
        .configurationDisplayName("Кольца и ритм дня")
        .description("Восстановление, нагрузка, сон и мини-цель на одном экране.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - 3. Стресс и график динамики (Bevel / Athlytic)

struct StressTrendWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SportTimelineEntry
    private var snap: SportWidgetSnapshot { entry.snapshot }

    var body: some View {
        let score = snap.stressScore ?? 30
        let tint = WidgetPalette.stressColor(snap.stressScore)

        return WidgetSurface {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform.path.ecg")
                            .foregroundStyle(tint)
                        Text("СТРЕСС")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tint)
                    }
                    Text("\(score)")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                    Text(snap.stressZoneTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 2)
                    Text("Огонёк: \(snap.streakDays) дн.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("УРОВЕНЬ СТРЕССА")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tint)
                        Text("\(score)/100")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                        Text(snap.stressZoneTitle)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer()
                        Text(String(format: "Долг сна: %.1f ч", snap.sleepDebtHours))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .frame(width: 110, alignment: .leading)

                    GeometryReader { geo in
                        let pts = snap.stressSeries
                        let maxV = max(100.0, Double(pts.map(\.score).max() ?? 100))
                        Path { path in
                            for (idx, p) in pts.enumerated() {
                                let x = pts.count > 1 ? geo.size.width * CGFloat(idx) / CGFloat(pts.count - 1) : 0
                                let y = geo.size.height * (1.0 - CGFloat(Double(p.score) / maxV))
                                if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                                else { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }
                    .padding(10)
                    .background(WidgetPalette.cardFill)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }
}

struct StressTrendWidget: Widget {
    let kind = "StressTrendWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SportWidgetProvider()) { entry in
            StressTrendWidgetView(entry: entry)
        }
        .configurationDisplayName("Стресс и динамика")
        .description("Индекс стресса 0–100 и график колебаний.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - 4. Капсулы монитора здоровья (Bevel)

struct HealthCapsulesWidgetView: View {
    let entry: SportTimelineEntry
    private var snap: SportWidgetSnapshot { entry.snapshot }

    var body: some View {
        let items = Array(snap.monitorCapsules.prefix(3))
        return WidgetSurface {
            VStack(alignment: .leading, spacing: 8) {
                Text("МОНИТОР ЗДОРОВЬЯ")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))

                HStack(spacing: 10) {
                    ForEach(items) { item in
                        let c: Color = {
                            guard let ok = item.isInRange else { return WidgetPalette.strain }
                            return ok ? WidgetPalette.accent : WidgetPalette.warn
                        }()
                        VStack(spacing: 6) {
                            Text(item.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            GeometryReader { geo in
                                let pos = min(1, max(0, item.normalizedPosition))
                                let y = geo.size.height * (1.0 - pos)
                                ZStack(alignment: .top) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.12))
                                        .frame(width: 6)
                                    Circle()
                                        .fill(c)
                                        .frame(width: 12, height: 12)
                                        .offset(y: max(0, min(geo.size.height - 12, y - 6)))
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .frame(height: 56)

                            Text("\(item.valueText) \(item.unitText)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background(WidgetPalette.cardFill)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }
}

struct HealthCapsulesWidget: Widget {
    let kind = "HealthCapsulesWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SportWidgetProvider()) { entry in
            HealthCapsulesWidgetView(entry: entry)
        }
        .configurationDisplayName("Монитор здоровья")
        .description("Положение ключевых биомаркеров в диапазоне нормы.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

@main
struct SportWidgetBundle: WidgetBundle {
    var body: some Widget {
        AICoachWidget()
        DayRingsWidget()
        StressTrendWidget()
        HealthCapsulesWidget()
    }
}
