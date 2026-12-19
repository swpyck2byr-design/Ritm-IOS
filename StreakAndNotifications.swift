import Foundation
import UserNotifications
import Combine

// MARK: - Состояние огонька (серии тренировок) и вехи

enum StreakDayStatus: String, Codable {
    case trained      // Была тренировка
    case restDay      // Выходной / заморозка
    case missed       // Пропуск
}

struct StreakMilestone: Equatable {
    let title: String
    let nextTargetDays: Int?
    let daysRemaining: Int?

    static func forStreak(_ days: Int) -> StreakMilestone {
        let milestones = [7, 14, 30, 60, 100, 180, 365]
        let rankTitle: String = {
            switch days {
            case 100...: return "Режим машины"
            case 60..<100: return "Железная серия"
            case 30..<60: return "Месяц в строю"
            case 14..<30: return "Две недели"
            case 7..<14: return "В ритме"
            case 1..<7: return "Разогрев"
            default: return "Новый старт"
            }
        }()

        if let next = milestones.first(where: { $0 > days }) {
            return StreakMilestone(
                title: rankTitle,
                nextTargetDays: next,
                daysRemaining: max(1, next - days)
            )
        }
        return StreakMilestone(title: rankTitle, nextTargetDays: nil, daysRemaining: nil)
    }
}

struct StreakSnapshot {
    let currentStreak: Int
    let longestStreak: Int
    let isTodayCompleted: Bool
    let isTodayRestDay: Bool
    let restDaysUsedThisWeek: Int
    let weeklyRestLimit: Int
    let autoProtectedReason: String?
    let milestone: StreakMilestone

    var remainingRestDays: Int {
        max(0, weeklyRestLimit - restDaysUsedThisWeek)
    }
}

@MainActor
final class WorkoutStreakManager: ObservableObject {
    @Published private(set) var snapshot = StreakSnapshot(
        currentStreak: 0,
        longestStreak: 0,
        isTodayCompleted: false,
        isTodayRestDay: false,
        restDaysUsedThisWeek: 0,
        weeklyRestLimit: 2,
        autoProtectedReason: nil,
        milestone: .forStreak(0)
    )

    private let restDatesKey = "sport.streak.restDates.v1"
    private let longestKey = "sport.streak.longest.v1"
    private let weeklyRestLimit = 2

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var savedRestDayKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: restDatesKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: restDatesKey) }
    }

    func recalculate(workouts: [WorkoutSummaryItem], recovery: Int?) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let todayKey = dayKey(for: today)

        var trainedKeys: Set<String> = []
        for w in workouts where w.durationMinutes >= 5 {
            trainedKeys.insert(dayKey(for: cal.startOfDay(for: w.date)))
        }

        var restKeys = savedRestDayKeys
        var autoReason: String? = nil

        if !trainedKeys.contains(todayKey), let rec = recovery, rec < 35 {
            restKeys.insert(todayKey)
            autoReason = "Автозащита: восстановление \(rec)%"
        }

        let weekUsed = countRestDaysInCurrentWeek(restKeys: restKeys, trainedKeys: trainedKeys, today: today)

        let isTodayTrained = trainedKeys.contains(todayKey)
        let isTodayRest = !isTodayTrained && restKeys.contains(todayKey)

        var streak = 0
        var cursor = today

        if !isTodayTrained && !isTodayRest {
            cursor = cal.date(byAdding: .day, value: -1, to: today) ?? today
        }

        for _ in 0..<180 {
            let key = dayKey(for: cursor)
            if trainedKeys.contains(key) {
                streak += 1
            } else if restKeys.contains(key) {
                // Выходной сохраняет серию, но не прибавляет +1
            } else {
                break
            }
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        let prevLongest = UserDefaults.standard.integer(forKey: longestKey)
        let best = max(prevLongest, streak)
        if best != prevLongest {
            UserDefaults.standard.set(best, forKey: longestKey)
        }

        snapshot = StreakSnapshot(
            currentStreak: streak,
            longestStreak: best,
            isTodayCompleted: isTodayTrained,
            isTodayRestDay: isTodayRest,
            restDaysUsedThisWeek: weekUsed,
            weeklyRestLimit: weeklyRestLimit,
            autoProtectedReason: autoReason,
            milestone: StreakMilestone.forStreak(streak)
        )
    }

    func toggleTodayRestDay(workouts: [WorkoutSummaryItem], recovery: Int?) {
        let todayKey = dayKey(for: Calendar.current.startOfDay(for: Date()))
        var keys = savedRestDayKeys

        if keys.contains(todayKey) {
            keys.remove(todayKey)
        } else {
            guard snapshot.remainingRestDays > 0 else { return }
            keys.insert(todayKey)
        }
        savedRestDayKeys = keys
        recalculate(workouts: workouts, recovery: recovery)
    }

    private func countRestDaysInCurrentWeek(restKeys: Set<String>, trainedKeys: Set<String>, today: Date) -> Int {
        var cal = Calendar.current
        cal.firstWeekday = 2
        guard let weekStart = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today)) else {
            return 0
        }
        var count = 0
        for offset in 0..<7 {
            guard let d = cal.date(byAdding: .day, value: offset, to: weekStart) else { continue }
            let k = dayKey(for: d)
            if restKeys.contains(k) && !trainedKeys.contains(k) {
                count += 1
            }
        }
        return count
    }

    private func dayKey(for date: Date) -> String {
        Self.dayFormatter.string(from: date)
    }
}

// MARK: - Менеджер локальных уведомлений (разминка)

@MainActor
final class StretchNotificationManager: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: enabledKey)
            guard !isUpdatingInternally else { return }
            Task { await rescheduleIfNeeded() }
        }
    }

    @Published var intervalHours: Int {
        didSet {
            UserDefaults.standard.set(intervalHours, forKey: intervalKey)
            guard !isUpdatingInternally else { return }
            Task { await rescheduleIfNeeded() }
        }
    }

    @Published var permissionDenied: Bool = false

    private var isUpdatingInternally = false
    private let enabledKey = "sport.notif.stretch.enabled.v1"
    private let intervalKey = "sport.notif.stretch.intervalHours.v1"
    private let idPrefix = "sport.stretch.reminder."

    init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        let savedInterval = UserDefaults.standard.integer(forKey: intervalKey)
        self.intervalHours = savedInterval > 0 ? savedInterval : 2
    }

    private func setEnabledSilently(_ value: Bool) {
        isUpdatingInternally = true
        isEnabled = value
        isUpdatingInternally = false
    }

    func enableAndRequestPermission() async {
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            permissionDenied = !granted
            if granted {
                setEnabledSilently(true)
                await rescheduleIfNeeded()
            } else {
                setEnabledSilently(false)
                await removePendingReminders()
            }
        } catch {
            permissionDenied = true
            setEnabledSilently(false)
            await removePendingReminders()
        }
    }

    private func removePendingReminders() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let oldIds = pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: oldIds)
    }

    func rescheduleIfNeeded() async {
        await removePendingReminders()

        guard isEnabled else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            permissionDenied = true
            setEnabledSilently(false)
            return
        }

        let messages = [
            "Встань на 2 минуты: потяни спину, плечи и шею.",
            "Время размяться — сделай 10 приседаний или лёгкую растяжку.",
            "Перерыв от экрана: разомни кисти, поясницу и пройдись по комнате.",
            "Небольшая разминка сейчас вернёт фокус и снимет зажим в мышцах."
        ]

        let step = max(1, min(4, intervalHours))
        var hour = 10
        var index = 0

        while hour <= 20 {
            var comps = DateComponents()
            comps.hour = hour
            comps.minute = 0

            let content = UNMutableNotificationContent()
            content.title = "Время размяться"
            content.body = messages[index % messages.count]
            content.sound = .default

            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
            let req = UNNotificationRequest(
                identifier: "\(idPrefix)\(hour)",
                content: content,
                trigger: trigger
            )
            try? await center.add(req)

            hour += step
            index += 1
        }
    }
}
