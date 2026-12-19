import Foundation
import HealthKit

/// Лёгкая копия сэмпла HealthKit, чтобы анализ не зависел от HK-объектов.
struct RawSleepSample {
    enum Kind { case inBed, awake, rem, core, deep, unspecified }
    let kind: Kind
    let start: Date
    let end: Date
    let source: String
}

enum SleepAnalyzer {

    // MARK: Конвертация из HealthKit

    static func raw(from sample: HKCategorySample) -> RawSleepSample? {
        guard let v = HKCategoryValueSleepAnalysis(rawValue: sample.value) else { return nil }
        let kind: RawSleepSample.Kind
        switch v {
        case .inBed: kind = .inBed
        case .awake: kind = .awake
        case .asleepREM: kind = .rem
        case .asleepCore: kind = .core
        case .asleepDeep: kind = .deep
        case .asleepUnspecified: kind = .unspecified
        @unknown default: return nil
        }
        return RawSleepSample(
            kind: kind,
            start: sample.startDate,
            end: sample.endDate,
            source: sample.sourceRevision.source.name
        )
    }

    // MARK: Анализ одной ночи

    /// Анализирует окно [windowStart, windowEnd) и возвращает основную ночную сессию сна.
    /// Главные правила точности:
    ///  1. Берём ОДИН источник (тот, где есть фазы сна — Apple Watch и т.п.),
    ///     иначе iPhone и часы дублируют друг друга и сон «раздувается».
    ///  2. Перекрывающиеся интервалы обрезаются, ничего не считается дважды.
    ///  3. Паузы до 90 минут внутри ночи считаются бодрствованием, а не новой сессией.
    ///  4. Дневной сон (короче основной ночной сессии) в ночь не попадает.
    static func analyze(samples: [RawSleepSample], windowStart: Date, windowEnd: Date) -> SleepNight {
        let inWindow = samples.filter { $0.end > windowStart && $0.start < windowEnd && $0.end > $0.start }
        guard !inWindow.isEmpty else { return SleepNight() }

        // 1. Выбор источника
        let sleepKinds: Set<RawSleepSample.Kind> = [.rem, .core, .deep, .unspecified]
        var stagedBySource: [String: TimeInterval] = [:]
        var asleepBySource: [String: TimeInterval] = [:]
        for s in inWindow {
            let d = s.end.timeIntervalSince(s.start)
            if s.kind == .rem || s.kind == .core || s.kind == .deep {
                stagedBySource[s.source, default: 0] += d
            }
            if sleepKinds.contains(s.kind) {
                asleepBySource[s.source, default: 0] += d
            }
        }
        let chosenSource: String? = {
            if let best = stagedBySource.max(by: { $0.value < $1.value }), best.value > 0 { return best.key }
            if let best = asleepBySource.max(by: { $0.value < $1.value }), best.value > 0 { return best.key }
            return nil
        }()
        guard let source = chosenSource else { return SleepNight() }

        let hasStages = (stagedBySource[source] ?? 0) > 0

        // 2. Интервалы выбранного источника (сон + бодрствование), обрезаем перекрытия
        let own = inWindow
            .filter { $0.source == source && $0.kind != .inBed }
            .sorted { $0.start < $1.start }

        var cursor = windowStart
        var flat: [SleepSegment] = []
        for s in own {
            let start = max(s.start, cursor, windowStart)
            let end = min(s.end, windowEnd)
            guard end > start else { continue }
            let stage: SleepStage
            switch s.kind {
            case .awake: stage = .awake
            case .rem: stage = .rem
            case .deep: stage = .deep
            case .core, .unspecified: stage = .core
            case .inBed: continue
            }
            // склеиваем соседние сегменты одной фазы
            if let last = flat.last, last.stage == stage, abs(last.end.timeIntervalSince(start)) < 1 {
                flat[flat.count - 1] = SleepSegment(stage: stage, start: last.start, end: end)
            } else {
                flat.append(SleepSegment(stage: stage, start: start, end: end))
            }
            cursor = end
        }
        guard !flat.isEmpty else { return SleepNight() }

        // 3. Разбиваем на сессии (разрыв > 90 мин = новая сессия)
        let maxGap: TimeInterval = 90 * 60
        var sessions: [[SleepSegment]] = []
        var current: [SleepSegment] = []
        for seg in flat {
            if let last = current.last, seg.start.timeIntervalSince(last.end) > maxGap {
                sessions.append(current)
                current = []
            }
            current.append(seg)
        }
        if !current.isEmpty { sessions.append(current) }

        func asleepSeconds(_ segs: [SleepSegment]) -> TimeInterval {
            segs.filter { $0.stage != .awake }.reduce(0) { $0 + $1.duration }
        }

        // 4. Основная сессия — самая долгая
        guard var main = sessions.max(by: { asleepSeconds($0) < asleepSeconds($1) }),
              asleepSeconds(main) > 10 * 60 else { return SleepNight() }

        // Обрезаем «бодрствование» по краям сессии (до засыпания / после пробуждения)
        while let first = main.first, first.stage == .awake { main.removeFirst() }
        while let last = main.last, last.stage == .awake { main.removeLast() }
        guard let firstAsleep = main.first, let lastAsleep = main.last else { return SleepNight() }

        // Заполняем дыры между сегментами как бодрствование (чтобы гипнограмма была сплошной)
        var filled: [SleepSegment] = []
        for seg in main {
            if let last = filled.last {
                let gap = seg.start.timeIntervalSince(last.end)
                if gap > 30 {
                    filled.append(SleepSegment(stage: .awake, start: last.end, end: seg.start))
                }
            }
            filled.append(seg)
        }

        // 5. Время в постели: ищем inBed любого источника, пересекающийся с сессией
        let sessionStart = firstAsleep.start
        let sessionEnd = lastAsleep.end
        let inBed = inWindow.filter {
            $0.kind == .inBed && $0.end > sessionStart.addingTimeInterval(-3 * 3600) && $0.start < sessionEnd.addingTimeInterval(3 * 3600)
        }
        var bedStart = sessionStart
        var bedEnd = sessionEnd
        for b in inBed where b.start <= sessionEnd && b.end >= sessionStart {
            bedStart = min(bedStart, b.start)
            bedEnd = max(bedEnd, b.end)
        }
        // inBed не должен «растягиваться» больше чем на 45 минут вокруг сна
        bedStart = max(bedStart, sessionStart.addingTimeInterval(-45 * 60))
        bedEnd = min(bedEnd, sessionEnd.addingTimeInterval(45 * 60))

        // 6. Итоги
        var night = SleepNight()
        night.segments = filled
        night.bedStart = bedStart
        night.bedEnd = bedEnd
        night.hasStageData = hasStages
        night.sourceName = source
        night.latencyMinutes = max(0, min(90, sessionStart.timeIntervalSince(bedStart) / 60))

        for seg in filled {
            switch seg.stage {
            case .deep: night.deepSeconds += seg.duration
            case .rem: night.remSeconds += seg.duration
            case .core: night.coreSeconds += seg.duration
            case .awake: night.awakeSeconds += seg.duration
            }
        }
        night.asleepSeconds = night.deepSeconds + night.remSeconds + night.coreSeconds
        night.awakenings = filled.filter { $0.stage == .awake && $0.duration >= 120 }.count
        return night
    }

    // MARK: Оценка сна 0–100

    static func score(for night: SleepNight, targetHours: Double = 8.0) -> Int {
        guard night.asleepSeconds > 0 else { return 0 }

        let duration = min(1.0, night.asleepHours / targetHours)
        let efficiencyRaw = night.efficiency > 0 ? night.efficiency : 0.9
        let efficiency = min(1.0, max(0, (efficiencyRaw - 0.65) / 0.30))   // 65% → 0, 95% → 1
        let wakePenalty = min(0.25, Double(max(0, night.awakenings - 2)) * 0.05)

        let raw: Double
        if night.hasStageData {
            let deep = stageScore(night.share(night.deepSeconds), lo: 0.13, hi: 0.23)
            let rem = stageScore(night.share(night.remSeconds), lo: 0.20, hi: 0.25)
            raw = duration * 0.50 + deep * 0.17 + rem * 0.13 + efficiency * 0.20
        } else {
            raw = duration * 0.75 + efficiency * 0.25
        }
        return Int((max(0, raw - wakePenalty) * 100).rounded()).clamped(to: 0...100)
    }

    private static func stageScore(_ share: Double, lo: Double, hi: Double) -> Double {
        if share >= lo && share <= hi { return 1 }
        if share < lo { return max(0, share / lo) }
        return max(0, 1 - (share - hi) / hi)
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
