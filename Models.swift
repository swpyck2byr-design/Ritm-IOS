import Foundation
import HealthKit

enum MetricCategory: String, CaseIterable, Identifiable {
    case heart = "Сердце и сосуды"
    case sleep = "Сон и восстановление"
    case activity = "Активность и спорт"
    case body = "Тело и биометрия"
    case respiratory = "Дыхание и кислород"
    case nutrition = "Питание и вода"
    case hearing = "Слух и среда"
    case events = "События и симптомы (Локально)"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .heart: return "heart.fill"
        case .sleep: return "moon.stars.fill"
        case .activity: return "flame.fill"
        case .body: return "figure.stand"
        case .respiratory: return "lungs.fill"
        case .nutrition: return "fork.knife"
        case .hearing: return "ear.fill"
        case .events: return "lock.shield.fill"
        }
    }
}

struct DailyDataPoint: Identifiable, Hashable, Codable {
    var id: Date { date }
    let date: Date
    let value: Double
}

struct HealthMetricItem: Identifiable, Codable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let categoryRaw: String
    let unitString: String
    let latestValue: Double?
    let latestDate: Date?
    let baselineMin: Double?
    let baselineMax: Double?
    let average14Days: Double?
    let history30Days: [DailyDataPoint]
    let isPrivateLocalOnly: Bool

    var category: MetricCategory {
        MetricCategory(rawValue: categoryRaw) ?? .body
    }

    init(
        id: String,
        title: String,
        subtitle: String,
        icon: String,
        category: MetricCategory,
        unitString: String,
        latestValue: Double?,
        latestDate: Date?,
        baselineMin: Double?,
        baselineMax: Double?,
        average14Days: Double?,
        history30Days: [DailyDataPoint],
        isPrivateLocalOnly: Bool
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.categoryRaw = category.rawValue
        self.unitString = unitString
        self.latestValue = latestValue
        self.latestDate = latestDate
        self.baselineMin = baselineMin
        self.baselineMax = baselineMax
        self.average14Days = average14Days
        self.history30Days = history30Days
        self.isPrivateLocalOnly = isPrivateLocalOnly
    }

    var isWithinNormalRange: Bool? {
        guard let val = latestValue, let min = baselineMin, let max = baselineMax else { return nil }
        return val >= min && val <= max
    }

    var statusText: String {
        guard let val = latestValue else { return "Нет данных" }
        guard let min = baselineMin, let max = baselineMax else { return "Зафиксировано" }
        if val < min { return "Ниже нормы" }
        if val > max { return "Выше нормы" }
        return "В норме"
    }

    var formattedLatest: String {
        guard let val = latestValue else { return "Нет данных" }
        return Self.formatNumber(val) + (unitString.isEmpty ? "" : " \(unitString)")
    }

    var formattedValueOnly: String {
        guard let val = latestValue else { return "—" }
        return Self.formatNumber(val)
    }

    var formattedBaselineRange: String {
        guard let min = baselineMin, let max = baselineMax else { return "—" }
        return "\(Self.formatNumber(min))–\(Self.formatNumber(max)) \(unitString)"
    }

    var formattedAvg14d: String {
        guard let avg = average14Days else { return "Нет данных" }
        return Self.formatNumber(avg) + (unitString.isEmpty ? "" : " \(unitString)")
    }

    static func formatNumber(_ value: Double) -> String {
        if value >= 100 || value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", value)
        } else if value < 10 {
            return String(format: "%.2f", value)
        } else {
            return String(format: "%.1f", value)
        }
    }
}

struct HealthEventItem: Identifiable, Codable {
    let id: String
    let title: String
    let count14Days: Int
    let lastDate: Date?
}

struct WorkoutSummaryItem: Identifiable, Codable, Hashable {
    let id: UUID
    let activityName: String
    let durationMinutes: Double
    let calories: Double
    let startDate: Date
    let date: Date
    let avgHeartRate: Double?
    let maxHeartRate: Double?
    let trimpScore: Double
    let zoneMinutes: [Int] // Z1..Z5
    let heartRateSeries: [DailyDataPoint]

    init(
        id: UUID = UUID(),
        activityName: String,
        durationMinutes: Double,
        calories: Double,
        startDate: Date? = nil,
        date: Date,
        avgHeartRate: Double? = nil,
        maxHeartRate: Double? = nil,
        trimpScore: Double = 0,
        zoneMinutes: [Int] = [0, 0, 0, 0, 0],
        heartRateSeries: [DailyDataPoint] = []
    ) {
        self.id = id
        self.activityName = activityName
        self.durationMinutes = durationMinutes
        self.calories = calories
        self.startDate = startDate ?? date.addingTimeInterval(-durationMinutes * 60)
        self.date = date
        self.avgHeartRate = avgHeartRate
        self.maxHeartRate = maxHeartRate
        self.trimpScore = trimpScore
        self.zoneMinutes = zoneMinutes
        self.heartRateSeries = heartRateSeries
    }
}

struct UserBioProfile: Codable {
    var age: Int?
    var biologicalSex: String
    var weightKg: Double?
    var heightCm: Double?
}

struct CardioLoadStatus: Codable {
    var acuteLoad7d: Double
    var chronicLoad42d: Double
    var statusTitle: String
    var statusDescription: String
    var ratio: Double = 0
    var dailyLoad: [DailyDataPoint] = []
    var weeklyLoad: [DailyDataPoint] = []
    var zoneMinutes: [Int] = [0, 0, 0, 0, 0]
    var maxHR: Double = 190
}

// MARK: - Сон по фазам и ночные витальные показатели

enum SleepStage: String, CaseIterable, Identifiable, Codable {
    case awake = "Бодрствование"
    case rem = "REM"
    case core = "Базовый"
    case deep = "Глубокий"

    var id: String { rawValue }

    var level: Int {
        switch self {
        case .awake: return 0
        case .rem: return 1
        case .core: return 2
        case .deep: return 3
        }
    }
}

struct SleepSegment: Identifiable, Codable {
    var id = UUID()
    let stage: SleepStage
    let start: Date
    let end: Date
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

struct NightVitalPoint: Identifiable, Codable {
    var id: Date { date }
    let date: Date
    let heartRate: Double?
    let respiratoryRate: Double?
}

struct SleepNight: Codable {
    var segments: [SleepSegment] = []
    var bedStart: Date? = nil
    var bedEnd: Date? = nil
    var hasStageData: Bool = false
    var sourceName: String = ""
    var awakenings: Int = 0
    var latencyMinutes: Double = 0
    var asleepSeconds: TimeInterval = 0
    var deepSeconds: TimeInterval = 0
    var remSeconds: TimeInterval = 0
    var coreSeconds: TimeInterval = 0
    var awakeSeconds: TimeInterval = 0
    var nightVitals: [NightVitalPoint] = []
    var lowestNightHR: Double? = nil
    var avgNightRespRate: Double? = nil

    var asleepHours: Double { asleepSeconds / 3600 }
    var deepHours: Double { deepSeconds / 3600 }
    var remHours: Double { remSeconds / 3600 }
    var coreHours: Double { coreSeconds / 3600 }
    var awakeMinutes: Double { awakeSeconds / 60 }
    var inBedHours: Double {
        guard let s = bedStart, let e = bedEnd else { return 0 }
        return e.timeIntervalSince(s) / 3600
    }
    var efficiency: Double {
        let bed = inBedHours
        return bed > 0 ? min(1, asleepHours / bed) : 0
    }
    var isEmpty: Bool { segments.isEmpty }

    func share(_ seconds: TimeInterval) -> Double {
        asleepSeconds > 0 ? seconds / asleepSeconds : 0
    }
}

struct SleepRegularityStats: Codable {
    var bedtimeSpreadMinutes: Int
    var wakeSpreadMinutes: Int
    var regularityScore: Int // 0...100
    var sleepDebtHours: Double
    var recommendedBedtime: Date?
    var recommendedWakeTime: Date?
    var explanation: String
}

struct IllnessWarningStatus: Codable {
    var isTriggered: Bool
    var severityTitle: String
    var explanation: String
    var deviatedSignals: [String]
}

struct DailyStressPoint: Identifiable, Codable {
    var id: Date { date }
    let date: Date
    let stressScore: Int // 0...100
    let heartRate: Double
}

struct BevelScores: Codable {
    var recovery: Int?
    var strain: Double?
    var sleepScore: Int?
    var sleepHours: Double?
    var deepSleepHours: Double?
    var remSleepHours: Double?
    var hrvLatest: Double?
    var hrvBaseline: Double?
    var rhrLatest: Double?
    var rhrBaseline: Double?
    var vo2MaxLatest: Double?
    var wristTempDelta: Double?
    var cardioLoad: CardioLoadStatus
    var coreSleepHours: Double = 0
    var awakeMinutes: Double = 0
    var sleepEfficiency: Double = 0
    var stepsToday: Int? = nil
    var flightsClimbedToday: Int? = nil
    var activeCaloriesToday: Double? = nil
    var recoveryHistory30d: [DailyDataPoint] = []
    var todayTrainingAdvice: String = "Недостаточно данных для точного прогноза"
    var whyRecoveryReasons: [String] = []
    var whyStrainReasons: [String] = []
    var whySleepReasons: [String] = []
    var sleepRegularity: SleepRegularityStats? = nil
    var illnessWarning: IllnessWarningStatus? = nil
    var daytimeStressSeries: [DailyStressPoint] = []
    var currentStressScore: Int? = nil
    var travelModeActive: Bool = false
    var travelTimezoneOffsetHours: Int = 0
}

struct AIWorkoutPlanDay: Identifiable, Codable {
    var id = UUID()
    let dayName: String
    let workoutTitle: String
    let duration: String
    let targetZone: String
    let description: String

    enum CodingKeys: String, CodingKey {
        case dayName, workoutTitle, duration, targetZone, description
    }
}

// MARK: - Силовой журнал

struct StrengthSetEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var weightKg: Double
    var reps: Int
    var isWarmup: Bool = false

    /// Расчётный разовый максимум (формула Эпли)
    var estimated1RM: Double {
        guard reps > 0 else { return weightKg }
        if reps == 1 { return weightKg }
        return weightKg * (1.0 + Double(reps) / 30.0)
    }
}

enum MuscleGroup: String, CaseIterable, Codable, Identifiable {
    case chest = "Грудь"
    case back = "Спина"
    case legs = "Ноги"
    case shoulders = "Плечи"
    case arms = "Руки"
    case core = "Кор"
    case fullBody = "Всё тело"

    var id: String { rawValue }
    var recoveryHoursNeeded: Double {
        switch self {
        case .legs, .back: return 60
        case .chest, .shoulders, .fullBody: return 48
        case .arms, .core: return 36
        }
    }
}

struct StrengthExerciseLog: Identifiable, Codable, Hashable {
    var id = UUID()
    var exerciseName: String
    var muscleGroup: MuscleGroup
    var sets: [StrengthSetEntry]

    var bestWeight: Double {
        sets.filter { !$0.isWarmup }.map(\.weightKg).max() ?? 0
    }

    var best1RM: Double {
        sets.filter { !$0.isWarmup }.map(\.estimated1RM).max() ?? 0
    }

    var totalVolumeKg: Double {
        sets.filter { !$0.isWarmup }.reduce(0) { $0 + $1.weightKg * Double($1.reps) }
    }
}

struct StrengthWorkoutSession: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var title: String
    var exercises: [StrengthExerciseLog]
    var note: String = ""

    var totalVolumeKg: Double {
        exercises.reduce(0) { $0 + $1.totalVolumeKg }
    }
}

// MARK: - Питание, вода и кофеин по времени

struct MealEntry: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var title: String
    var calories: Double
    var proteinG: Double
    var fatG: Double
    var carbsG: Double
    var aiNote: String
}

struct CaffeineIntakeLog: Identifiable, Codable {
    var id = UUID()
    var time: Date
    var mg: Double
    var drinkTitle: String
}

// MARK: - Ручные замеры и добавки

struct ManualVitalRecord: Identifiable, Codable {
    enum Kind: String, CaseIterable, Codable, Identifiable {
        case weight = "Вес (кг)"
        case bodyFat = "Жир (%)"
        case bloodPressure = "Давление (мм рт.ст.)"
        case glucose = "Глюкоза (ммоль/л)"

        var id: String { rawValue }
    }

    var id = UUID()
    var date: Date
    var kind: Kind
    var primaryValue: Double
    var secondaryValue: Double? // для диастолического давления
}

struct SupplementItem: Identifiable, Codable {
    var id = UUID()
    var name: String
    var dose: String
    var timeOfDay: String
    var takenDates: [String] = [] // yyyy-MM-dd
}

// MARK: - Личный эксперимент на себе

struct PersonalExperiment: Identifiable, Codable {
    var id = UUID()
    var title: String
    var hypothesis: String
    var factorId: String
    var targetBehavior: Bool // true = делать, false = отказаться
    var startDate: Date
    var durationDays: Int
    var isCompleted: Bool = false
}

// MARK: - Сравнение недель

struct WeekComparisonSummary {
    let currentStrainAvg: Double
    let previousStrainAvg: Double
    let currentSleepAvg: Double
    let previousSleepAvg: Double
    let currentRecoveryAvg: Int
    let previousRecoveryAvg: Int
    let currentWorkoutsCount: Int
    let previousWorkoutsCount: Int
}
