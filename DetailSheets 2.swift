import SwiftUI
import Charts

enum SleepFormat {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func duration(_ hours: Double) -> String {
        let totalMinutes = Int((hours * 60).rounded())
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h == 0 { return "\(m) м" }
        if m == 0 { return "\(h) ч" }
        return "\(h) ч \(m) м"
    }

    static func time(_ date: Date?) -> String {
        guard let date else { return "—" }
        return timeFormatter.string(from: date)
    }
}

struct SleepStageBar: View {
    let night: SleepNight

    var body: some View {
        Canvas { context, size in
            guard let start = night.segments.first?.start,
                  let end = night.segments.last?.end,
                  end > start else { return }
            let total = end.timeIntervalSince(start)
            for seg in night.segments {
                let x = size.width * seg.start.timeIntervalSince(start) / total
                let w = max(1, size.width * seg.duration / total)
                let rect = CGRect(x: x, y: 0, width: w, height: size.height)
                context.fill(Path(rect), with: .color(seg.stage.color.opacity(seg.stage == .awake ? 0.9 : 1)))
            }
        }
        .frame(height: 16)
        .clipShape(Capsule())
    }
}

private struct SheetScaffold<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            ZStack {
                RitmTheme.background.ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        content()
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct AIAskButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.soft()
            action()
        } label: {
            HStack {
                Image(systemName: "sparkles")
                Text(title)
            }
            .font(.ritm(15, .bold))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(RitmTheme.accent)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.pressable)
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    var tint: Color = RitmTheme.textPrimary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.ritm(11, .medium))
                .foregroundStyle(RitmTheme.textSecondary)
            Text(value)
                .font(.ritm(17, .bold).monospacedDigit())
                .foregroundStyle(tint)
                .minimumScaleFactor(0.8)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RitmTheme.subtleFill)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Сон: детали, гипнограмма и ночной пульс/дыхание

struct SleepDetailSheet: View {
    let night: SleepNight
    let history: [SleepNight]
    let score: Int
    var onAskAI: (String) -> Void

    @State private var selectedVitalDate: Date? = nil

    private static let timeLabelFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    private struct StagePoint: Identifiable {
        let id = UUID()
        let date: Date
        let stage: SleepStage
        let hours: Double
    }

    private var historyPoints: [StagePoint] {
        var out: [StagePoint] = []
        out.reserveCapacity(history.count * 3)
        for n in history where !n.isEmpty {
            guard let day = n.bedEnd else { continue }
            out.append(StagePoint(date: day, stage: .deep, hours: n.deepHours))
            out.append(StagePoint(date: day, stage: .rem, hours: n.remHours))
            out.append(StagePoint(date: day, stage: .core, hours: n.coreHours))
        }
        return out
    }

    private var averageSleep: Double? {
        let valid = history.filter { !$0.isEmpty }
        guard !valid.isEmpty else { return nil }
        return valid.map(\.asleepHours).reduce(0, +) / Double(valid.count)
    }

    private var nightHRPoints: [DailyDataPoint] {
        night.nightVitals.compactMap { pt in
            guard let hr = pt.heartRate else { return nil }
            return DailyDataPoint(date: pt.date, value: hr)
        }
    }

    private var selectedHRPoint: DailyDataPoint? {
        guard let selectedVitalDate, !nightHRPoints.isEmpty else { return nil }
        return nightHRPoints.min {
            abs($0.date.timeIntervalSince(selectedVitalDate)) < abs($1.date.timeIntervalSince(selectedVitalDate))
        }
    }

    var body: some View {
        SheetScaffold(title: "Сон") {
            if night.isEmpty {
                LiquidGlassCard(tint: RitmTheme.sleepIndigo) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Нет данных о сне", systemImage: "moon.zzz.fill")
                            .font(.ritm(16, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                        Text("Наденьте Apple Watch на ночь и включите отслеживание сна в приложении «Здоровье» → Сон.")
                            .font(.ritm(13))
                            .foregroundStyle(RitmTheme.textSecondary)
                    }
                }
            } else {
                header
                hypnogramCard
                if !night.nightVitals.isEmpty { nightVitalsCard }
                stagesCard
                statsGrid
                if !historyPoints.isEmpty { historyCard }
                sourceNote
                AIAskButton(title: "Разобрать мой сон с AI-коучем") {
                    onAskAI(aiPrompt)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(SleepFormat.duration(night.asleepHours))
                    .font(.ritm(38, .bold).monospacedDigit())
                    .foregroundStyle(RitmTheme.textPrimary)
                Text("\(SleepFormat.time(night.bedStart)) – \(SleepFormat.time(night.bedEnd))")
                    .font(.ritm(14, .medium))
                    .foregroundStyle(RitmTheme.textSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(score)%")
                    .font(.ritm(28, .bold).monospacedDigit())
                    .foregroundStyle(RitmTheme.sleepIndigo)
                Text("оценка сна")
                    .font(.ritm(12, .medium))
                    .foregroundStyle(RitmTheme.textSecondary)
            }
        }
    }

    private var hypnogramCard: some View {
        LiquidGlassCard(tint: RitmTheme.sleepIndigo) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Гипнограмма")
                    .font(.ritm(14, .semibold))
                    .foregroundStyle(RitmTheme.textSecondary)

                if night.hasStageData {
                    let order = [SleepStage.awake, .rem, .core, .deep].map(\.title)
                    let lower = night.segments.first?.start ?? Date()
                    let upper = night.segments.last?.end ?? Date()

                    Chart(night.segments) { seg in
                        RectangleMark(
                            xStart: .value("Начало", seg.start),
                            xEnd: .value("Конец", seg.end),
                            y: .value("Фаза", seg.stage.title),
                            height: .ratio(0.7)
                        )
                        .foregroundStyle(seg.stage.color)
                        .cornerRadius(3)
                    }
                    .chartYScale(domain: order)
                    .chartXScale(domain: lower...upper)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.hour().minute())
                        }
                    }
                    .frame(height: 190)
                } else {
                    SleepStageBar(night: night)
                    Text("Детальные фазы доступны при наличии данных стадий сна (watchOS 9+).")
                        .font(.ritm(11))
                        .foregroundStyle(RitmTheme.textTertiary)
                }
            }
        }
    }

    private var nightVitalsCard: some View {
        let hrPoints = nightHRPoints
        let respCount = night.nightVitals.reduce(0) { $0 + ($1.respiratoryRate == nil ? 0 : 1) }

        return LiquidGlassCard(tint: RitmTheme.recoveryRed) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Пульс и дыхание во сне")
                        .font(.ritm(14, .semibold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Spacer()
                    if let pt = selectedHRPoint {
                        Text("\(Int(pt.value.rounded())) уд/мин · \(Self.timeLabelFormatter.string(from: pt.date))")
                            .font(.ritm(12, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.recoveryRed)
                    } else if let low = night.lowestNightHR {
                        Text("мин. пульс \(Int(low.rounded())) уд/мин")
                            .font(.ritm(12, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.recoveryGreen)
                    }
                }

                if !hrPoints.isEmpty {
                    Chart {
                        ForEach(hrPoints) { pt in
                            LineMark(
                                x: .value("Время", pt.date),
                                y: .value("Пульс", pt.value)
                            )
                            .interpolationMethod(.linear)
                            .foregroundStyle(RitmTheme.recoveryRed)
                        }

                        if let pt = selectedHRPoint {
                            RuleMark(x: .value("Время", pt.date))
                                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                                .foregroundStyle(RitmTheme.textSecondary.opacity(0.8))

                            PointMark(
                                x: .value("Время", pt.date),
                                y: .value("Пульс", pt.value)
                            )
                            .foregroundStyle(Color.white)
                            .symbolSize(64)
                        }
                    }
                    .chartXSelection(value: $selectedVitalDate)
                    .frame(height: 130)
                    .onChange(of: selectedHRPoint?.id) { oldID, newID in
                        if newID != nil && newID != oldID {
                            Haptics.selectionChanged()
                        }
                    }
                }

                if let avgResp = night.avgNightRespRate {
                    Text(String(format: "Средняя частота дыхания за ночь: %.1f вд/мин (точек дыхания: %d)", avgResp, respCount))
                        .font(.ritm(12))
                        .foregroundStyle(RitmTheme.textSecondary)
                }
            }
        }
    }

    private var stagesCard: some View {
        LiquidGlassCard {
            VStack(spacing: 14) {
                ForEach([SleepStage.deep, .rem, .core], id: \.self) { stage in
                    stageRow(stage)
                }
                HStack {
                    Circle().fill(SleepStage.awake.color).frame(width: 9, height: 9)
                    Text("Бодрствование в течение ночи")
                        .font(.ritm(14, .semibold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Spacer()
                    Text(SleepFormat.duration(night.awakeSeconds / 3600))
                        .font(.ritm(14, .bold).monospacedDigit())
                        .foregroundStyle(RitmTheme.textPrimary)
                }
            }
        }
    }

    private func stageStatusText(share: Double, range: ClosedRange<Double>) -> String {
        if share < range.lowerBound { return "Ниже нормы" }
        if share > range.upperBound { return "Выше нормы" }
        return "В норме"
    }

    private func stageRow(_ stage: SleepStage) -> some View {
        let seconds: TimeInterval = {
            switch stage {
            case .deep: return night.deepSeconds
            case .rem: return night.remSeconds
            case .core: return night.coreSeconds
            case .awake: return night.awakeSeconds
            }
        }()
        let share = night.share(seconds)
        let range = stage.normalShare

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(stage.color).frame(width: 9, height: 9)
                Text(stage.title)
                    .font(.ritm(14, .semibold))
                    .foregroundStyle(RitmTheme.textPrimary)
                Spacer()
                Text("\(SleepFormat.duration(seconds / 3600)) · \(Int((share * 100).rounded()))%")
                    .font(.ritm(14, .bold).monospacedDigit())
                    .foregroundStyle(RitmTheme.textPrimary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(RitmTheme.subtleFill)
                    if let range {
                        Capsule()
                            .fill(stage.color.opacity(0.25))
                            .frame(width: geo.size.width * (range.upperBound - range.lowerBound) / 0.6)
                            .offset(x: geo.size.width * range.lowerBound / 0.6)
                    }
                    Capsule()
                        .fill(stage.color)
                        .frame(width: max(6, geo.size.width * min(share, 0.6) / 0.6))
                }
            }
            .frame(height: 8)

            if let range, night.hasStageData {
                HStack {
                    Text(stageStatusText(share: share, range: range))
                        .font(.ritm(11, .semibold))
                        .foregroundStyle(stage.color)
                    Spacer()
                    Text("Норма: \(Int(range.lowerBound * 100))–\(Int(range.upperBound * 100))% сна")
                        .font(.ritm(11))
                        .foregroundStyle(RitmTheme.textTertiary)
                }
            }
        }
    }

    private var statsGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                StatTile(title: "В постели", value: SleepFormat.duration(night.inBedHours))
                StatTile(title: "Эффективность", value: "\(Int((night.efficiency * 100).rounded()))%",
                         tint: night.efficiency >= 0.85 ? RitmTheme.recoveryGreen : RitmTheme.recoveryYellow)
            }
            HStack(spacing: 10) {
                StatTile(title: "Засыпание", value: "\(Int(night.latencyMinutes.rounded())) мин")
                StatTile(title: "Пробуждения", value: "\(night.awakenings)")
            }
        }
    }

    private var historyCard: some View {
        LiquidGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Последние 14 ночей")
                        .font(.ritm(14, .semibold))
                        .foregroundStyle(RitmTheme.textSecondary)
                    Spacer()
                    if let avg = averageSleep {
                        Text("в среднем \(SleepFormat.duration(avg))")
                            .font(.ritm(12, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.sleepIndigo)
                    }
                }

                Chart(historyPoints) { p in
                    BarMark(
                        x: .value("Ночь", p.date, unit: .day),
                        y: .value("Часы", p.hours)
                    )
                    .foregroundStyle(by: .value("Фаза", p.stage.title))
                }
                .chartForegroundStyleScale(
                    domain: [SleepStage.deep, .core, .rem].map(\.title),
                    range: [SleepStage.deep, .core, .rem].map(\.color)
                )
                .frame(height: 190)
            }
        }
    }

    private var sourceNote: some View {
        Text("Источник данных: \(night.sourceName.isEmpty ? "Apple Health" : night.sourceName).")
            .font(.ritm(11))
            .foregroundStyle(RitmTheme.textTertiary)
    }

    private var aiPrompt: String {
        "Разбери мой сон прошлой ночью: всего \(SleepFormat.duration(night.asleepHours)), глубокий \(SleepFormat.duration(night.deepHours)), REM \(SleepFormat.duration(night.remHours)), базовый \(SleepFormat.duration(night.coreHours)), мин. пульс \(night.lowestNightHR.map { "\(Int($0)) уд/мин" } ?? "—"). Что улучшить?"
    }
}

// MARK: - Детали отдельной тренировки

struct WorkoutDetailSheet: View {
    let workout: WorkoutSummaryItem
    let maxHR: Double
    var onAskAI: (String) -> Void

    @State private var selectedHRDate: Date? = nil

    private var selectedHRPoint: DailyDataPoint? {
        guard let selectedHRDate, !workout.heartRateSeries.isEmpty else { return nil }
        return workout.heartRateSeries.min {
            abs($0.date.timeIntervalSince(selectedHRDate)) < abs($1.date.timeIntervalSince(selectedHRDate))
        }
    }

    var body: some View {
        SheetScaffold(title: workout.activityName) {
            LiquidGlassCard(tint: RitmTheme.strainBlue) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(workout.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.ritm(13))
                        .foregroundStyle(RitmTheme.textSecondary)
                    HStack(spacing: 10) {
                        StatTile(title: "Длительность", value: "\(Int(workout.durationMinutes)) мин")
                        StatTile(title: "Расход", value: "\(Int(workout.calories)) ккал")
                    }
                    HStack(spacing: 10) {
                        StatTile(title: "Средний пульс", value: workout.avgHeartRate.map { "\(Int($0)) уд/м" } ?? "—")
                        StatTile(title: "Макс. пульс", value: workout.maxHeartRate.map { "\(Int($0)) уд/м" } ?? "—")
                    }
                }
            }

            if !workout.heartRateSeries.isEmpty {
                LiquidGlassCard(tint: RitmTheme.recoveryRed) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("График пульса во время тренировки")
                                .font(.ritm(14, .bold))
                                .foregroundStyle(RitmTheme.textPrimary)
                            Spacer()
                            if let pt = selectedHRPoint {
                                Text("\(Int(pt.value.rounded())) уд/м · \(SleepFormat.time(pt.date))")
                                    .font(.ritm(12, .bold).monospacedDigit())
                                    .foregroundStyle(RitmTheme.recoveryRed)
                            }
                        }
                        Chart {
                            ForEach(workout.heartRateSeries) { pt in
                                LineMark(
                                    x: .value("Время", pt.date),
                                    y: .value("Пульс", pt.value)
                                )
                                .interpolationMethod(.linear)
                                .foregroundStyle(RitmTheme.recoveryRed)
                            }

                            if let pt = selectedHRPoint {
                                RuleMark(x: .value("Время", pt.date))
                                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                                    .foregroundStyle(RitmTheme.textSecondary.opacity(0.8))

                                PointMark(
                                    x: .value("Время", pt.date),
                                    y: .value("Пульс", pt.value)
                                )
                                .foregroundStyle(Color.white)
                                .symbolSize(64)
                            }
                        }
                        .chartXSelection(value: $selectedHRDate)
                        .frame(height: 180)
                        .onChange(of: selectedHRPoint?.id) { oldID, newID in
                            if newID != nil && newID != oldID {
                                Haptics.selectionChanged()
                            }
                        }
                    }
                }
            }

            if !workout.zoneMinutes.isEmpty {
                let names = ["Z1 · Лёгкая", "Z2 · Аэробная", "Z3 · Темповая", "Z4 · Порог", "Z5 · Максимум"]
                LiquidGlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Пульсовые зоны")
                            .font(.ritm(14, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                        ForEach(0..<min(5, workout.zoneMinutes.count), id: \.self) { i in
                            HStack {
                                Text(names[i]).font(.ritm(13)).foregroundStyle(RitmTheme.textPrimary)
                                Spacer()
                                Text("\(workout.zoneMinutes[i]) мин").font(.ritm(13, .bold).monospacedDigit()).foregroundStyle(RitmTheme.strainBlue)
                            }
                        }
                    }
                }
            }

            AIAskButton(title: "Разобрать тренировку с AI-коучем") {
                onAskAI("Разбери тренировку «\(workout.activityName)» (\(Int(workout.durationMinutes)) мин, \(Int(workout.calories)) ккал, ср. пульс \(workout.avgHeartRate.map { "\(Int($0))" } ?? "—"), макс. \(workout.maxHeartRate.map { "\(Int($0))" } ?? "—"), TRIMP \(Int(workout.trimpScore))). Как она повлияет на восстановление?")
            }
        }
    }
}

// MARK: - Кардионагрузка: детали

struct CardioDetailSheet: View {
    let load: CardioLoadStatus
    let vo2Max: Double?
    let restingHR: Double?
    let restingBaseline: Double?
    let workouts: [WorkoutSummaryItem]
    var onAskAI: (String) -> Void

    @State private var selectedLoadDate: Date? = nil

    private var hasData: Bool { load.chronicLoad42d > 1 }

    private var selectedLoadPoint: DailyDataPoint? {
        guard let selectedLoadDate, !load.dailyLoad.isEmpty else { return nil }
        return load.dailyLoad.min {
            abs($0.date.timeIntervalSince(selectedLoadDate)) < abs($1.date.timeIntervalSince(selectedLoadDate))
        }
    }

    var body: some View {
        SheetScaffold(title: "Кардионагрузка") {
            statusCard
            if hasData {
                gaugeCard
                loadTiles
                dailyChartCard
                weeklyCard
                zonesCard
            }
            fitnessCard
            howItWorksCard
            AIAskButton(title: "Разобрать нагрузку с AI-коучем") {
                onAskAI(aiPrompt)
            }
        }
    }

    private var statusCard: some View {
        LiquidGlassCard(tint: RitmTheme.strainBlue) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(load.statusTitle)
                        .font(.ritm(24, .bold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Spacer()
                    if hasData {
                        Text(String(format: "×%.2f", load.ratio))
                            .font(.ritm(14, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.strainBlue)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RitmTheme.strainBlue.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
                Text(load.statusDescription)
                    .font(.ritm(14))
                    .foregroundStyle(RitmTheme.textSecondary)
            }
        }
    }

    private var gaugeCard: some View {
        let zones: [(range: ClosedRange<Double>, color: Color, title: String)] = [
            (0.0...0.8, RitmTheme.strainBlue, "Мало"),
            (0.8...1.3, RitmTheme.recoveryGreen, "Оптимум"),
            (1.3...1.5, RitmTheme.recoveryYellow, "Пик"),
            (1.5...2.0, RitmTheme.recoveryRed, "Перегруз")
        ]
        let maxScale = 2.0
        return LiquidGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Острая нагрузка к базовой")
                    .font(.ritm(14, .semibold))
                    .foregroundStyle(RitmTheme.textSecondary)

                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .leading) {
                        HStack(spacing: 2) {
                            ForEach(zones.indices, id: \.self) { i in
                                let z = zones[i]
                                Capsule()
                                    .fill(z.color.opacity(0.55))
                                    .frame(width: max(0, w * (z.range.upperBound - z.range.lowerBound) / maxScale - 2))
                            }
                        }
                        Circle()
                            .fill(RitmTheme.textPrimary)
                            .frame(width: 16, height: 16)
                            .offset(x: w * min(load.ratio, maxScale) / maxScale - 8)
                    }
                    .frame(height: 16)
                }
                .frame(height: 16)

                HStack {
                    ForEach(zones.indices, id: \.self) { i in
                        Text(zones[i].title)
                            .font(.ritm(10, .medium))
                            .foregroundStyle(RitmTheme.textTertiary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private var loadTiles: some View {
        HStack(spacing: 10) {
            StatTile(title: "Острая (7 дн)", value: "\(Int(load.acuteLoad7d.rounded())) ед/д")
            StatTile(title: "Базовая (42 дн)", value: "\(Int(load.chronicLoad42d.rounded())) ед/д")
        }
    }

    private var dailyChartCard: some View {
        LiquidGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Нагрузка по дням (6 недель)")
                        .font(.ritm(14, .semibold))
                        .foregroundStyle(RitmTheme.textSecondary)
                    Spacer()
                    if let pt = selectedLoadPoint {
                        Text("\(Int(pt.value.rounded())) ед · \(pt.date.formatted(.dateTime.day().month(.abbreviated)))")
                            .font(.ritm(12, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.strainBlue)
                    }
                }

                let recentStart = load.dailyLoad.suffix(7).first?.date ?? Date()
                Chart {
                    ForEach(load.dailyLoad) { p in
                        let isSelected = selectedLoadPoint?.id == p.id
                        BarMark(
                            x: .value("День", p.date, unit: .day),
                            y: .value("Нагрузка", p.value)
                        )
                        .foregroundStyle(
                            isSelected
                                ? RitmTheme.accent
                                : (p.date >= recentStart ? RitmTheme.strainBlue : RitmTheme.strainBlue.opacity(0.35))
                        )
                        .cornerRadius(2)
                    }
                    RuleMark(y: .value("База", load.chronicLoad42d))
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                        .foregroundStyle(RitmTheme.recoveryGreen)
                        .annotation(position: .top, alignment: .trailing) {
                            Text("база")
                                .font(.ritm(10, .bold))
                                .foregroundStyle(RitmTheme.recoveryGreen)
                        }
                }
                .chartXSelection(value: $selectedLoadDate)
                .frame(height: 175)
                .onChange(of: selectedLoadPoint?.id) { oldID, newID in
                    if newID != nil && newID != oldID {
                        Haptics.selectionChanged()
                    }
                }
            }
        }
    }

    private var weeklyCard: some View {
        let maxValue = max(load.weeklyLoad.map(\.value).max() ?? 1, 1)
        return LiquidGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Сумма по неделям")
                    .font(.ritm(14, .semibold))
                    .foregroundStyle(RitmTheme.textSecondary)

                ForEach(Array(load.weeklyLoad.enumerated()), id: \.element.id) { index, week in
                    let isCurrent = index == load.weeklyLoad.count - 1
                    HStack(spacing: 10) {
                        Text(week.date.formatted(.dateTime.day().month(.abbreviated)))
                            .font(.ritm(12, .medium))
                            .foregroundStyle(RitmTheme.textSecondary)
                            .frame(width: 56, alignment: .leading)
                        GeometryReader { geo in
                            Capsule()
                                .fill(isCurrent ? RitmTheme.strainBlue : RitmTheme.strainBlue.opacity(0.4))
                                .frame(width: max(4, geo.size.width * week.value / maxValue))
                        }
                        .frame(height: 8)
                        Text("\(Int(week.value.rounded()))")
                            .font(.ritm(12, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.textPrimary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var zonesCard: some View {
        let zones: [(title: String, range: ClosedRange<Double>, color: Color)] = [
            ("Z1 · Лёгкая", 0.50...0.60, RitmTheme.strainBlue.opacity(0.7)),
            ("Z2 · Аэробная", 0.60...0.70, RitmTheme.recoveryGreen),
            ("Z3 · Темповая", 0.70...0.80, RitmTheme.recoveryYellow),
            ("Z4 · Порог", 0.80...0.90, RitmTheme.recoveryRed.opacity(0.85)),
            ("Z5 · Максимум", 0.90...1.00, RitmTheme.recoveryRed)
        ]
        let maxMinutes = max(load.zoneMinutes.max() ?? 1, 1)
        let peakHR = max(load.maxHR, 120)

        return LiquidGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Пульсовые зоны за 7 дней")
                    .font(.ritm(14, .semibold))
                    .foregroundStyle(RitmTheme.textSecondary)

                ForEach(0..<5, id: \.self) { i in
                    let z = zones[i]
                    let minutes = load.zoneMinutes.indices.contains(i) ? load.zoneMinutes[i] : 0
                    let loBPM = Int((peakHR * z.range.lowerBound).rounded())
                    let hiBPM = Int((peakHR * z.range.upperBound).rounded())

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Circle().fill(z.color).frame(width: 8, height: 8)
                            Text(z.title)
                                .font(.ritm(13, .semibold))
                                .foregroundStyle(RitmTheme.textPrimary)
                            Text("\(loBPM)–\(hiBPM) уд/м")
                                .font(.ritm(11))
                                .foregroundStyle(RitmTheme.textSecondary)
                            Spacer()
                            Text("\(minutes) мин")
                                .font(.ritm(13, .bold).monospacedDigit())
                                .foregroundStyle(RitmTheme.textPrimary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(RitmTheme.subtleFill)
                                Capsule()
                                    .fill(z.color)
                                    .frame(width: minutes == 0 ? 0 : max(6, geo.size.width * Double(minutes) / Double(maxMinutes)))
                            }
                        }
                        .frame(height: 7)
                    }
                }
            }
        }
    }

    private var fitnessCard: some View {
        LiquidGlassCard(tint: RitmTheme.accent) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Кардиовыносливость")
                    .font(.ritm(14, .semibold))
                    .foregroundStyle(RitmTheme.textSecondary)

                HStack(spacing: 10) {
                    StatTile(title: "VO2 Max", value: vo2Max.map { String(format: "%.1f", $0) } ?? "Нет данных")
                    StatTile(title: "Пульс в покое", value: restingHR.map { "\(Int($0.rounded())) уд/мин" } ?? "Нет данных")
                }
                if let base = restingBaseline {
                    Text("Средний пульс покоя за 30 дней: \(Int(base.rounded())) уд/мин.")
                        .font(.ritm(12))
                        .foregroundStyle(RitmTheme.textSecondary)
                }
            }
        }
    }

    private var howItWorksCard: some View {
        LiquidGlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Как это считается")
                    .font(.ritm(14, .semibold))
                    .foregroundStyle(RitmTheme.textSecondary)
                Text("Нагрузка рассчитывается по пульсу из Apple Health с учётом интенсивности зон и экспоненциально взвешенного среднего: острая нагрузка — за 7 дней, базовая — за 42 дня.")
                    .font(.ritm(12))
                    .foregroundStyle(RitmTheme.textSecondary)
            }
        }
    }

    private var aiPrompt: String {
        "Разбери мою кардионагрузку: статус «\(load.statusTitle)», острая \(Int(load.acuteLoad7d)) ед/д, базовая \(Int(load.chronicLoad42d)) ед/д, отношение \(String(format: "%.2f", load.ratio)). Как мне тренироваться на этой неделе?"
    }
}

// MARK: - Детали показателя здоровья (в стиле Bevel с интерактивным графиком)

enum ChartRangeOption: String, CaseIterable {
    case d7 = "7Д"
    case d14 = "14Д"
    case d30 = "30Д"
}

struct MetricDetailSheet: View {
    let metric: HealthMetricItem
    var onAskAI: (String) -> Void

    @State private var range: ChartRangeOption = .d30
    @State private var selectedDate: Date? = nil

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM yyyy 'г.'"
        return f
    }()

    private var displayedPoints: [DailyDataPoint] {
        let sorted = metric.history30Days.sorted { $0.date < $1.date }
        switch range {
        case .d7: return Array(sorted.suffix(7))
        case .d14: return Array(sorted.suffix(14))
        case .d30: return sorted
        }
    }

    private var averageValue: Double? {
        guard !displayedPoints.isEmpty else { return nil }
        return displayedPoints.map(\.value).reduce(0, +) / Double(displayedPoints.count)
    }

    private var selectedPoint: DailyDataPoint? {
        guard let selectedDate, !displayedPoints.isEmpty else { return nil }
        return displayedPoints.min {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }
    }

    private var activeValue: Double? {
        selectedPoint?.value ?? metric.latestValue
    }

    private var activeValueText: String {
        guard let v = activeValue else { return metric.formattedValueOnly }
        return metric.unitString == "мс" || metric.unitString == "уд/мин"
            ? "\(Int(v.rounded()))"
            : String(format: "%.1f", v)
    }

    private var activeDateText: String {
        guard let date = selectedPoint?.date ?? displayedPoints.last?.date else { return "—" }
        return Self.dateFormatter.string(from: date)
    }

    private var statusText: String {
        guard let v = activeValue, let minV = metric.baselineMin, let maxV = metric.baselineMax else {
            return metric.statusText
        }
        if v < minV { return "Ниже нормы" }
        if v > maxV { return "Выше нормы" }
        return "Нормальный диапазон"
    }

    private var statusColor: Color {
        guard let v = activeValue, let minV = metric.baselineMin, let maxV = metric.baselineMax else {
            return RitmTheme.textSecondary
        }
        if v < minV { return RitmTheme.recoveryYellow }
        if v > maxV { return RitmTheme.recoveryRed }
        return RitmTheme.recoveryGreen
    }

    var body: some View {
        SheetScaffold(title: metric.title) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(activeValueText)
                        .font(.ritm(42, .bold).monospacedDigit())
                        .foregroundStyle(RitmTheme.textPrimary)
                    Text(metric.unitString)
                        .font(.ritm(20, .semibold))
                        .foregroundStyle(RitmTheme.textPrimary.opacity(0.85))
                    Spacer()
                    Text(statusText)
                        .font(.ritm(13, .bold))
                        .foregroundStyle(statusColor)
                }

                HStack {
                    Text(activeDateText)
                        .font(.ritm(13, .medium))
                        .foregroundStyle(RitmTheme.textSecondary)
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(RitmTheme.textTertiary)
                        Text(metric.formattedBaselineRange)
                            .font(.ritm(13, .semibold).monospacedDigit())
                            .foregroundStyle(RitmTheme.textPrimary)
                    }
                }
            }

            LiquidGlassCard(padding: 14) {
                if displayedPoints.isEmpty {
                    Text("Недостаточно данных за выбранный период в Apple Health.")
                        .font(.ritm(14))
                        .foregroundStyle(RitmTheme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    Chart {
                        if let min = metric.baselineMin, let max = metric.baselineMax {
                            RectangleMark(
                                yStart: .value("Мин", min),
                                yEnd: .value("Макс", max)
                            )
                            .foregroundStyle(RitmTheme.recoveryGreen.opacity(0.14))
                        }

                        if let avg = averageValue, selectedPoint == nil {
                            RuleMark(y: .value("Среднее", avg))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                                .foregroundStyle(RitmTheme.recoveryGreen.opacity(0.75))
                                .annotation(position: .top, alignment: .center) {
                                    Text(String(format: "Ср. %.1f %@", avg, metric.unitString))
                                        .font(.ritm(11, .bold).monospacedDigit())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(RitmTheme.recoveryGreen.opacity(0.85))
                                        .clipShape(Capsule())
                                }
                        }

                        ForEach(displayedPoints) { point in
                            LineMark(
                                x: .value("Дата", point.date),
                                y: .value("Значение", point.value)
                            )
                            .interpolationMethod(.linear)
                            .foregroundStyle(RitmTheme.recoveryGreen)
                            .lineStyle(StrokeStyle(lineWidth: 2.5))
                        }

                        if let pt = selectedPoint {
                            RuleMark(x: .value("Дата", pt.date))
                                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                                .foregroundStyle(RitmTheme.textSecondary.opacity(0.8))

                            PointMark(
                                x: .value("Дата", pt.date),
                                y: .value("Значение", pt.value)
                            )
                            .foregroundStyle(Color.white)
                            .symbolSize(68)
                        }
                    }
                    .chartXSelection(value: $selectedDate)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                                .foregroundStyle(RitmTheme.textTertiary)
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                .foregroundStyle(Color.white.opacity(0.08))
                            AxisValueLabel()
                                .foregroundStyle(RitmTheme.textTertiary)
                        }
                    }
                    .frame(height: 230)
                    .onChange(of: selectedPoint?.id) { oldID, newID in
                        if newID != nil && newID != oldID {
                            Haptics.selectionChanged()
                        }
                    }
                }
            }

            Picker("Период", selection: $range) {
                ForEach(ChartRangeOption.allCases, id: \.self) { opt in
                    Text(opt.rawValue).tag(opt)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: range) { _, _ in
                selectedDate = nil
            }

            LiquidGlassCard {
                VStack(spacing: 12) {
                    HStack {
                        Text("Личный диапазон нормы (30 дн)")
                            .font(.ritm(14))
                            .foregroundStyle(RitmTheme.textSecondary)
                        Spacer()
                        Text(metric.formattedBaselineRange)
                            .font(.ritm(14, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.textPrimary)
                    }
                    Divider()
                    HStack {
                        Text("Среднее за 14 дней")
                            .font(.ritm(14))
                            .foregroundStyle(RitmTheme.textSecondary)
                        Spacer()
                        Text(metric.formattedAvg14d)
                            .font(.ritm(14, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.textPrimary)
                    }
                }
            }

            AIAskButton(title: "Разобрать показатель с AI-коучем") {
                onAskAI("Разбери мой показатель «\(metric.title)»: сейчас \(metric.formattedLatest), моя норма \(metric.formattedBaselineRange). Что это значит и как улучшить?")
            }
        }
    }
}
