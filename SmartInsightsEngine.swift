import Foundation
import SwiftUI

// MARK: - 1. Долг сна и окно отбоя

struct SleepDebtSnapshot {
    let targetHoursPerNight: Double
    let accumulatedDebtHours: Double     // Накопленный дефицит за 7 ночей (>= 0)
    let surplusHours: Double             // Профицит, если спал больше нормы
    let nightsAnalyzed: Int
    let regularityPercent: Int?          // Регулярность отбоя/подъёма (0...100%)
    let recommendedBedtimeText: String   // Например, "22:45 – 23:15"
    let recommendedSleepNeedToday: Double
    let statusTitle: String
    let statusDetail: String
}

enum SleepDebtEngine {
    static func calculate(
        nights: [SleepNight],
        todayStrain: Double?,
        targetHours: Double = 8.0,
        wakeUpHour: Int = 7,
        wakeUpMinute: Int = 30
    ) -> SleepDebtSnapshot {
        let validNights = Array(nights.filter { !$0.isEmpty }.suffix(7))
        let safeTarget = max(6.0, min(10.0, targetHours))

        guard !validNights.isEmpty else {
            let need = safeTarget + extraNeedForStrain(todayStrain)
            let bedtime = formatBedtimeWindow(wakeHour: wakeUpHour, wakeMinute: wakeUpMinute, sleepHours: need)
            return SleepDebtSnapshot(
                targetHoursPerNight: safeTarget,
                accumulatedDebtHours: 0,
                surplusHours: 0,
                nightsAnalyzed: 0,
                regularityPercent: nil,
                recommendedBedtimeText: bedtime,
                recommendedSleepNeedToday: need,
                statusTitle: "Нет данных за неделю",
                statusDetail: "Наденьте часы на ночь, чтобы рассчитать долг сна и окно отбоя."
            )
        }

        var balance = 0.0
        for night in validNights {
            balance += (night.asleepHours - safeTarget)
        }

        let debt = max(0.0, -balance)
        let surplus = max(0.0, balance)

        let avg = validNights.map(\.asleepHours).reduce(0, +) / Double(validNights.count)
        let variance = validNights.map { pow($0.asleepHours - avg, 2) }.reduce(0, +) / Double(validNights.count)
        let stdDevHours = sqrt(variance)
        let regularity = max(35, min(100, Int((100.0 - stdDevHours * 22.0).rounded())))

        let debtPayback = min(1.0, debt * 0.35)
        let strainExtra = extraNeedForStrain(todayStrain)
        let todayNeed = min(10.5, safeTarget + debtPayback + strainExtra)

        let bedtime = formatBedtimeWindow(wakeHour: wakeUpHour, wakeMinute: wakeUpMinute, sleepHours: todayNeed)

        let title: String
        let detail: String
        if debt >= 3.0 {
            title = String(format: "Долг сна %.1f ч", debt)
            detail = String(format: "Накопился заметный недосып за %d ноч. Сегодня нужно %.1f ч сна — лучше лечь в %@.", validNights.count, todayNeed, bedtime)
        } else if debt >= 1.0 {
            title = String(format: "Небольшой долг %.1f ч", debt)
            detail = String(format: "Чтобы выровнять восстановление, заложите %.1f ч сна (отбой в %@).", todayNeed, bedtime)
        } else {
            title = "Долга сна нет"
            detail = String(format: "Режим в балансе (регулярность %d%%). Оптимальное окно отбоя: %@.", regularity, bedtime)
        }

        return SleepDebtSnapshot(
            targetHoursPerNight: safeTarget,
            accumulatedDebtHours: debt,
            surplusHours: surplus,
            nightsAnalyzed: validNights.count,
            regularityPercent: regularity,
            recommendedBedtimeText: bedtime,
            recommendedSleepNeedToday: todayNeed,
            statusTitle: title,
            statusDetail: detail
        )
    }

    private static func extraNeedForStrain(_ strain: Double?) -> Double {
        guard let s = strain else { return 0 }
        if s >= 16.0 { return 0.6 }
        if s >= 12.0 { return 0.35 }
        return 0.0
    }

    private static func formatBedtimeWindow(wakeHour: Int, wakeMinute: Int, sleepHours: Double) -> String {
        let wakeTotalMinutes = wakeHour * 60 + wakeMinute
        let sleepTotalMinutes = Int((sleepHours * 60.0).rounded()) + 15
        var startMin = (wakeTotalMinutes - sleepTotalMinutes) % (24 * 60)
        if startMin < 0 { startMin += 24 * 60 }
        let endMin = (startMin + 30) % (24 * 60)

        return "\(hhmm(startMin)) – \(hhmm(endMin))"
    }

    private static func hhmm(_ totalMinutes: Int) -> String {
        let h = (totalMinutes / 60) % 24
        let m = totalMinutes % 60
        return String(format: "%02d:%02d", h, m)
    }
}

// MARK: - 2. Уровень стресса в стиле Bevel

enum BevelStressZone {
    case low        // 0...25
    case moderate   // 26...50
    case elevated   // 51...75
    case high       // 76...100

    var title: String {
        switch self {
        case .low: return "Низкий"
        case .moderate: return "Умеренный"
        case .elevated: return "Повышенный"
        case .high: return "Высокий"
        }
    }

    var color: Color {
        switch self {
        case .low: return RitmTheme.recoveryGreen
        case .moderate: return RitmTheme.strainBlue
        case .elevated: return RitmTheme.recoveryYellow
        case .high: return RitmTheme.recoveryRed
        }
    }
}

struct BevelStressSnapshot {
    let score: Int               // 0...100
    let zone: BevelStressZone
    let primaryDriver: String
    let recommendation: String
    let hrvDeviationPercent: Int?
    let rhrDeltaBpm: Double?
}

enum StressScoreEngine {
    static func calculate(
        hrvLatest: Double?,
        hrvBaseline: Double?,
        rhrLatest: Double?,
        rhrBaseline: Double?,
        recovery: Int?,
        sleepDebtHours: Double,
        cardioLoad: CardioLoadStatus,
        journalStressScale: Double?
    ) -> BevelStressSnapshot {
        var rawScore = 34.0
        var drivers: [(weight: Double, text: String)] = []
        var hrvDevPct: Int? = nil
        var rhrDelta: Double? = nil

        if let hrv = hrvLatest, let base = hrvBaseline, base > 5 {
            let pct = ((hrv - base) / base) * 100.0
            hrvDevPct = Int(pct.rounded())
            if pct < 0 {
                let penalty = min(28.0, abs(pct) * 0.95)
                rawScore += penalty
                if pct <= -10 {
                    drivers.append((penalty, "HRV ниже базы на \(abs(Int(pct.rounded())))%"))
                }
            } else {
                let bonus = min(16.0, pct * 0.55)
                rawScore -= bonus
            }
        } else if let rec = recovery {
            let fromRec = Double(100 - rec) * 0.45
            rawScore = 18.0 + fromRec
        }

        if let rhr = rhrLatest, let base = rhrBaseline, base > 20 {
            let diff = rhr - base
            rhrDelta = diff
            if diff > 0 {
                let penalty = min(18.0, diff * 3.2)
                rawScore += penalty
                if diff >= 2.0 {
                    drivers.append((penalty, String(format: "пульс покоя +%.0f уд/м", diff)))
                }
            } else {
                rawScore -= min(8.0, abs(diff) * 1.8)
            }
        }

        if sleepDebtHours > 0.5 {
            let penalty = min(16.0, sleepDebtHours * 3.4)
            rawScore += penalty
            if sleepDebtHours >= 1.5 {
                drivers.append((penalty, String(format: "долг сна %.1f ч", sleepDebtHours)))
            }
        }

        if cardioLoad.chronicLoad42d > 1 {
            let ratio = cardioLoad.acuteLoad7d / cardioLoad.chronicLoad42d
            if ratio > 1.25 {
                let penalty = min(14.0, (ratio - 1.25) * 35.0)
                rawScore += penalty
                drivers.append((penalty, "всплеск нагрузки за 7 дн."))
            }
        }

        if let manual = journalStressScale, manual > 0 {
            let delta = (manual - 2.0) * 5.0
            rawScore += delta
            if manual >= 4 {
                drivers.append((12.0, "высокий стресс в журнале (\(Int(manual))/5)"))
            }
        }

        let clamped = max(5, min(98, Int(rawScore.rounded())))
        let zone: BevelStressZone = {
            switch clamped {
            case 0...25: return .low
            case 26...50: return .moderate
            case 51...75: return .elevated
            default: return .high
            }
        }()

        let topDriver: String
        if let strongest = drivers.max(by: { $0.weight < $1.weight }) {
            let second = drivers
                .sorted(by: { $0.weight > $1.weight })
                .dropFirst()
                .first
            if let second {
                topDriver = "Факторы: \(strongest.text), \(second.text)"
            } else {
                topDriver = "Главный фактор: \(strongest.text)"
            }
        } else {
            topDriver = "Вегетативная система в равновесии, биомаркеры спокойны"
        }

        let advice: String = {
            switch zone {
            case .low:
                return "Нервная система отлично переваривает нагрузку — можно смело работать в целевом темпе."
            case .moderate:
                return "Рабочий физиологический фон: делайте короткие паузы между задачами и держите водный баланс."
            case .elevated:
                return "Нагрузка на ЦНС повышена — избегайте позднего кофеина и добавьте 10–15 мин спокойной разгрузки вечером."
            case .high:
                return "Высокий стресс организма: лучше снизить интенсивность тренировки и лечь спать пораньше."
            }
        }()

        return BevelStressSnapshot(
            score: clamped,
            zone: zone,
            primaryDriver: topDriver,
            recommendation: advice,
            hrvDeviationPercent: hrvDevPct,
            rhrDeltaBpm: rhrDelta
        )
    }
}

// MARK: - 3. Мини-цель на сегодня (Daily Focus Goal)

struct DailyMiniGoal {
    let title: String
    let subtitle: String
    let icon: String
    let progress: Double
    let progressLabel: String
    let isCompleted: Bool
    let tint: Color
}

enum DailyGoalEngine {
    static func buildGoal(
        recovery: Int?,
        stress: BevelStressSnapshot,
        sleepDebt: SleepDebtSnapshot,
        stepsToday: Int?,
        streakSnapshot: StreakSnapshot
    ) -> DailyMiniGoal {
        let steps = stepsToday ?? 0
        let stepTarget = 8000

        if stress.zone == .high || (recovery ?? 70) < 40 {
            let done = streakSnapshot.isTodayRestDay || sleepDebt.accumulatedDebtHours < 1.0
            return DailyMiniGoal(
                title: "День разгрузки и ранний отбой",
                subtitle: "Стресс \(stress.score)/100 · заложите \(String(format: "%.1f", sleepDebt.recommendedSleepNeedToday)) ч сна (окно \(sleepDebt.recommendedBedtimeText))",
                icon: "leaf.fill",
                progress: done ? 1.0 : 0.45,
                progressLabel: streakSnapshot.isTodayRestDay ? "Отдых отмечен" : "В процессе",
                isCompleted: done,
                tint: RitmTheme.recoveryGreen
            )
        }

        if sleepDebt.accumulatedDebtHours >= 2.0 {
            let prog = min(1.0, Double(steps) / Double(stepTarget))
            return DailyMiniGoal(
                title: "Закрыть долг сна: отбой в \(sleepDebt.recommendedBedtimeText)",
                subtitle: String(format: "Дефицит %.1f ч · днём наберите %d шагов для глубокого сна", sleepDebt.accumulatedDebtHours, stepTarget),
                icon: "moon.zzz.fill",
                progress: prog,
                progressLabel: "\(steps)/\(stepTarget) ш.",
                isCompleted: false,
                tint: RitmTheme.sleepIndigo
            )
        }

        if !streakSnapshot.isTodayCompleted && !streakSnapshot.isTodayRestDay {
            let stepProg = min(0.85, Double(steps) / Double(stepTarget))
            return DailyMiniGoal(
                title: "Продлить серию (\(streakSnapshot.currentStreak) дн.)",
                subtitle: "Сделайте тренировку от 15 мин или отметьте выходной на карточке выше",
                icon: "flame.fill",
                progress: stepProg,
                progressLabel: "\(steps)/\(stepTarget) ш.",
                isCompleted: false,
                tint: .orange
            )
        }

        let prog = min(1.0, Double(steps) / Double(stepTarget))
        let completed = steps >= stepTarget
        return DailyMiniGoal(
            title: completed ? "Дневная цель выполнена!" : "Добрать \(stepTarget) шагов за день",
            subtitle: completed
                ? "Тренировка закрыта, стресс \(stress.zone.title.lowercased()) (\(stress.score)/100) — отличный баланс"
                : "Осталось \(max(0, stepTarget - steps)) шагов для поддержания обменного тонуса",
            icon: completed ? "checkmark.seal.fill" : "figure.walk",
            progress: prog,
            progressLabel: "\(steps)/\(stepTarget)",
            isCompleted: completed,
            tint: completed ? RitmTheme.recoveryGreen : RitmTheme.accent
        )
    }
}

// MARK: - 4. Режим «Состояние перед стартом» (Pre-Workout Check)

enum PreWorkoutReadinessLevel {
    case push
    case steady
    case light

    var color: Color {
        switch self {
        case .push: return RitmTheme.recoveryGreen
        case .steady: return RitmTheme.strainBlue
        case .light: return RitmTheme.recoveryYellow
        }
    }

    var badgeText: String {
        switch self {
        case .push: return "Готов к пику"
        case .steady: return "Рабочий режим"
        case .light: return "Лёгкий режим"
        }
    }
}

struct PreWorkoutCheckResult {
    let level: PreWorkoutReadinessLevel
    let headline: String
    let recommendedZone: String
    let recommendedDuration: String
    let warmupMinutes: Int
    let rationale: String
}

enum PreWorkoutCheckEngine {
    static func evaluate(
        recovery: Int?,
        sleepHours: Double,
        sleepDebtHours: Double,
        cardioLoad: CardioLoadStatus,
        streakDays: Int
    ) -> PreWorkoutCheckResult {
        let rec = recovery ?? 65
        let isOverreaching = cardioLoad.chronicLoad42d > 1 && (cardioLoad.acuteLoad7d / cardioLoad.chronicLoad42d) > 1.35

        if rec < 42 || isOverreaching || sleepDebtHours >= 4.0 {
            let reason: String
            if rec < 42 {
                reason = "Восстановление \(rec)% в красной/низкой зоне — тяжёлая работа сегодня усугубит недовосстановление."
            } else if isOverreaching {
                reason = "Острая нагрузка за 7 дней заметно выше базовой — высокий риск перегруза ЦНС."
            } else {
                reason = String(format: "Накоплен долг сна %.1f ч — организм хуже переварит высокий пульс.", sleepDebtHours)
            }
            return PreWorkoutCheckResult(
                level: .light,
                headline: "Зона 1–2 · Мобильность или лёгкое кардио",
                recommendedZone: "Зона 1–2 (55–70% ЧСС макс)",
                recommendedDuration: "25–40 мин",
                warmupMinutes: 12,
                rationale: reason
            )
        }

        if rec >= 70 && sleepHours >= 6.8 && sleepDebtHours < 2.0 {
            return PreWorkoutCheckResult(
                level: .push,
                headline: "Отличное окно для силовой или интервалов",
                recommendedZone: "Зона 3–4 (75–90% ЧСС макс)",
                recommendedDuration: "50–75 мин",
                warmupMinutes: 8,
                rationale: "Восстановление \(rec)%, сон \(String(format: "%.1f", sleepHours)) ч и баланс нагрузки позволяют работать на прогресс\(streakDays > 0 ? " и продлить серию (\(streakDays) дн.)" : "")."
            )
        }

        return PreWorkoutCheckResult(
            level: .steady,
            headline: "Стабильная аэробная или техническая сессия",
            recommendedZone: "Зона 2–3 (65–80% ЧСС макс)",
            recommendedDuration: "40–55 мин",
            warmupMinutes: 10,
            rationale: "Восстановление \(rec)% позволяет провести полноценную тренировку без выхода на предельный пульс."
        )
    }
}

// MARK: - 5. Трекер «Самые сильные дни» (Best Days)

struct BestDayRecord: Identifiable {
    let id: String
    let date: Date
    let dateFormatted: String
    let compositeScore: Int
    let recovery: Int?
    let sleepHours: Double
    let strain: Double?
    let drivers: [String]
}

private enum BestDaysFormatters {
    static let display: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "ru_RU")
        df.dateFormat = "d MMM, E"
        return df
    }()

    static let dayKey: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()
}

enum BestDaysEngine {
    @MainActor
    static func topDays(
        sleepNights: [SleepNight],
        workouts: [WorkoutSummaryItem],
        journalStore: JournalStore,
        limit: Int = 3
    ) -> [BestDayRecord] {
        let cal = Calendar.current
        let recentNights = sleepNights.filter { !$0.isEmpty }.suffix(30)
        guard !recentNights.isEmpty else { return [] }

        let df = BestDaysFormatters.display
        let keyFormatter = BestDaysFormatters.dayKey

        var records: [BestDayRecord] = []

        for (idx, night) in recentNights.enumerated() {
            let anchorDate = night.bedEnd ?? night.bedStart ?? cal.date(byAdding: .day, value: -(recentNights.count - 1 - idx), to: Date()) ?? Date()
            let dayStart = cal.startOfDay(for: anchorDate)
            let dayKey = keyFormatter.string(from: dayStart)

            let dayWorkouts = workouts.filter { cal.isDate($0.date, inSameDayAs: dayStart) }
            let workoutMinutes = dayWorkouts.map(\.durationMinutes).reduce(0, +)

            let sleepPts = min(55.0, (night.asleepHours / 8.0) * 55.0)
            let deepPts = min(20.0, (night.deepHours / 1.5) * 20.0)
            let activityPts = workoutMinutes > 0 ? min(25.0, 12.0 + (workoutMinutes / 60.0) * 13.0) : 8.0
            let totalScore = Int((sleepPts + deepPts + activityPts).rounded())

            var drivers: [String] = []
            drivers.append(String(format: "Сон %.1f ч (глубокий %.1f ч)", night.asleepHours, night.deepHours))

            if let firstW = dayWorkouts.first {
                drivers.append("\(firstW.activityName) · \(Int(workoutMinutes)) мин")
            }

            if let prevDay = cal.date(byAdding: .day, value: -1, to: dayStart),
               let prevEntry = journalStore.entries[keyFormatter.string(from: prevDay)] {
                let activeTitles = JournalStore.factors.filter { factor in
                    if factor.inputType == .toggle {
                        return prevEntry.toggleValues[factor.id] == true
                    } else {
                        return (prevEntry.numericValues[factor.id] ?? 0) > 0
                    }
                }.map(\.title)

                if !activeTitles.isEmpty {
                    drivers.append("Накануне: \(activeTitles.prefix(2).joined(separator: ", "))")
                }
            }

            let estimatedStrain: Double? = workoutMinutes > 0 ? min(21.0, 6.0 + workoutMinutes / 8.0) : nil

            records.append(
                BestDayRecord(
                    id: "\(dayKey)-\(idx)",
                    date: dayStart,
                    dateFormatted: df.string(from: dayStart).capitalized,
                    compositeScore: totalScore,
                    recovery: nil,
                    sleepHours: night.asleepHours,
                    strain: estimatedStrain,
                    drivers: drivers
                )
            )
        }

        return Array(
            records
                .sorted { $0.compositeScore > $1.compositeScore }
                .prefix(limit)
        )
    }
}

// MARK: - 6. Личные рекорды в моменте и живая реакция на ритм

struct PersonalMomentHighlight {
    let badge: String
    let title: String
    let detail: String
    let icon: String
    let tint: Color
    let rhythmReaction: String
}

enum PersonalMomentEngine {
    static func highlight(
        sleepNight: SleepNight,
        sleepNights: [SleepNight],
        stepsToday: Int?,
        avg7dSteps: Double?,
        streakSnapshot: StreakSnapshot,
        stress: BevelStressSnapshot,
        recovery: Int?
    ) -> PersonalMomentHighlight {
        let pastNights = Array(sleepNights.filter { !$0.isEmpty }.dropLast())
        let maxPastSleep = pastNights.map(\.asleepHours).max() ?? 0
        let currentSleep = sleepNight.asleepHours

        // 1. Новый рекорд сна среди предыдущих ночей
        if !sleepNight.isEmpty && currentSleep > maxPastSleep && maxPastSleep > 0 {
            let diff = currentSleep - maxPastSleep
            return PersonalMomentHighlight(
                badge: "ЛИЧНЫЙ РЕКОРД",
                title: String(format: "Лучший сон за серию: %.1f ч", currentSleep),
                detail: String(format: "На +%.1f ч больше твоего предыдущего максимума за последние ночи.", diff),
                icon: "trophy.fill",
                tint: RitmTheme.sleepIndigo,
                rhythmReaction: rhythmMessage(streak: streakSnapshot, stress: stress, recovery: recovery, lead: "Ночь зашла на ура — организм реально доспал своё.")
            )
        }

        // 2. Новый рекорд серии
        if streakSnapshot.currentStreak > 0 && streakSnapshot.currentStreak >= streakSnapshot.longestStreak && streakSnapshot.currentStreak >= 3 {
            return PersonalMomentHighlight(
                badge: "РЕКОРД СЕРИИ",
                title: "\(streakSnapshot.currentStreak) дн. в ритме — личный максимум",
                detail: "Держишь темп без лишней суеты. Следующая отметка — \(streakSnapshot.milestone.title.lowercased()).",
                icon: "flame.circle.fill",
                tint: .orange,
                rhythmReaction: rhythmMessage(streak: streakSnapshot, stress: stress, recovery: recovery, lead: "Красивый ход — стабильность без надрыва работает лучше всего.")
            )
        }

        // 3. Обгон своего среднего за 7 дней по шагам
        if let steps = stepsToday, let avgSteps = avg7dSteps, avgSteps > 100, Double(steps) > avgSteps {
            let pct = Int((((Double(steps) - avgSteps) / avgSteps) * 100).rounded())
            return PersonalMomentHighlight(
                badge: "ВЫШЕ СРЕДНЕГО 7Д",
                title: "Сегодня уже на +\(pct)% активнее обычного",
                detail: "\(steps) шагов против \(Int(avgSteps.rounded())) в среднем за неделю — отличный дневной тонус.",
                icon: "figure.walk.motion",
                tint: RitmTheme.recoveryGreen,
                rhythmReaction: rhythmMessage(streak: streakSnapshot, stress: stress, recovery: recovery, lead: "Движение сегодня пошло легко — держи этот темп, но не забывай про паузы.")
            )
        }

        // 4. Спокойный фон стресса в моменте
        if stress.zone == .low {
            return PersonalMomentHighlight(
                badge: "СПОКОЙНЫЙ ФОН",
                title: "Стресс на минимуме (\(stress.score)/100)",
                detail: "Показатели ровные — хороший момент для важных задач или качественной сессии.",
                icon: "sparkles",
                tint: RitmTheme.recoveryGreen,
                rhythmReaction: rhythmMessage(streak: streakSnapshot, stress: stress, recovery: recovery, lead: "По ритму видно, что система не дёргается — можно работать в своё удовольствие.")
            )
        }

        // Базовое живое сравнение с собой
        let fallbackTitle: String
        let fallbackDetail: String
        if let steps = stepsToday, let avgSteps = avg7dSteps, avgSteps > 0 {
            fallbackTitle = "Движение: \(steps) из ~\(Int(avgSteps.rounded())) шагов"
            fallbackDetail = "Сравниваем день с твоим обычным ритмом за 7 дней — без гонки за чужими цифрами."
        } else {
            fallbackTitle = "Ловим свой ритм дня"
            fallbackDetail = "Накопим ещё пару дней данных и подсветим личные рекорды и сдвиги в тонусе."
        }

        return PersonalMomentHighlight(
            badge: "В МОМЕНТЕ",
            title: fallbackTitle,
            detail: fallbackDetail,
            icon: "bolt.heart.fill",
            tint: RitmTheme.accent,
            rhythmReaction: rhythmMessage(streak: streakSnapshot, stress: stress, recovery: recovery, lead: "Идём ровно по твоему темпу.")
        )
    }

    private static func rhythmMessage(
        streak: StreakSnapshot,
        stress: BevelStressSnapshot,
        recovery: Int?,
        lead: String
    ) -> String {
        if streak.isTodayRestDay {
            return "\(lead) Сегодня законный выходной — серия в безопасности, можно спокойно выдохнуть."
        }
        if stress.zone == .high || (recovery ?? 75) < 40 {
            return "\(lead) Замечаю повышенную нагрузку на организм — лучше сегодня без лишнего надрыва."
        }
        if streak.isTodayCompleted {
            return "\(lead) День уже закрыт — остаток времени можно пустить на восстановление и сон."
        }
        return "\(lead) Если соберёшься на тренировку — огонёк скажет спасибо."
    }
}
