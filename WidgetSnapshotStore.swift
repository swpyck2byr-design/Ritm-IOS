import Foundation

struct WidgetMetricCapsule: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let valueText: String
    let unitText: String
    let normalizedPosition: Double // 0.0 ... 1.0 в пределах диапазона нормы
    let isInRange: Bool?
}

struct WidgetStressPoint: Identifiable, Codable, Hashable {
    var id: Int { hourIndex }
    let hourIndex: Int
    let score: Int // 0 ... 100
}

struct SportWidgetSnapshot: Codable {
    let updatedAt: Date
    let recovery: Int?
    let strain: Double?
    let sleepScore: Int?
    let sleepHours: Double?
    let stressScore: Int?
    let stressZoneTitle: String
    let sleepDebtHours: Double
    let recommendedBedtimeText: String
    let streakDays: Int
    let isTodayCompleted: Bool
    let isTodayRestDay: Bool
    let miniGoalTitle: String
    let miniGoalProgress: Double
    let coachHookTitle: String
    let coachHookPrompt: String
    let coachModelBadge: String
    let monitorCapsules: [WidgetMetricCapsule]
    let stressSeries: [WidgetStressPoint]

    static let placeholder = SportWidgetSnapshot(
        updatedAt: Date(),
        recovery: 82,
        strain: 11.4,
        sleepScore: 86,
        sleepHours: 7.8,
        stressScore: 28,
        stressZoneTitle: "Умеренный",
        sleepDebtHours: 0.6,
        recommendedBedtimeText: "22:45 – 23:15",
        streakDays: 7,
        isTodayCompleted: true,
        isTodayRestDay: false,
        miniGoalTitle: "Добрать 8 000 шагов",
        miniGoalProgress: 0.72,
        coachHookTitle: "Спросить про восстановление и план дня",
        coachHookPrompt: "Разбери моё восстановление, стресс и долг сна и дай точный план на сегодня.",
        coachModelBadge: "Gemini",
        monitorCapsules: [
            WidgetMetricCapsule(id: "hrv", title: "ВСР", valueText: "68", unitText: "мс", normalizedPosition: 0.65, isInRange: true),
            WidgetMetricCapsule(id: "rhr", title: "Пульс", valueText: "54", unitText: "уд/м", normalizedPosition: 0.45, isInRange: true),
            WidgetMetricCapsule(id: "sleep", title: "Сон", valueText: "7.8", unitText: "ч", normalizedPosition: 0.75, isInRange: true)
        ],
        stressSeries: [
            WidgetStressPoint(hourIndex: 0, score: 22),
            WidgetStressPoint(hourIndex: 1, score: 28),
            WidgetStressPoint(hourIndex: 2, score: 36),
            WidgetStressPoint(hourIndex: 3, score: 42),
            WidgetStressPoint(hourIndex: 4, score: 31),
            WidgetStressPoint(hourIndex: 5, score: 26)
        ]
    )
}

enum WidgetDeepLink {
    static let scheme = "sportritm"

    static func coachURL(prompt: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "coach"
        components.queryItems = [
            URLQueryItem(name: "prompt", value: prompt)
        ]
        return components.url ?? URL(string: "\(scheme)://coach")!
    }

    static func parseCoachPrompt(from url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == "coach" else {
            return nil
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let raw = items?.first(where: { $0.name == "prompt" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty {
            return raw
        }
        return "Разбери моё текущее состояние, восстановление, стресс и дай рекомендацию на сейчас."
    }
}

enum WidgetSnapshotStore {
    static let appGroupId = "group.com.melont1s.sport"
    private static let snapshotKey = "sport.widget.snapshot.v1"

    private static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupId)
    }

    static func save(_ snapshot: SportWidgetSnapshot) {
        guard let defaults = sharedDefaults,
              let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        defaults.set(data, forKey: snapshotKey)
    }

    static func load() -> SportWidgetSnapshot {
        guard let defaults = sharedDefaults,
              let data = defaults.data(forKey: snapshotKey),
              let decoded = try? JSONDecoder().decode(SportWidgetSnapshot.self, from: data) else {
            return .placeholder
        }
        return decoded
    }
}
