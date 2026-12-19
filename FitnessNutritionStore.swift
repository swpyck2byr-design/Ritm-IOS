import Foundation
import Combine
import LocalAuthentication

@MainActor
final class FitnessNutritionStore: ObservableObject {
    @Published var strengthSessions: [StrengthWorkoutSession] = []
    @Published var meals: [MealEntry] = []
    @Published var caffeineLogs: [CaffeineIntakeLog] = []
    @Published var waterTodayMl: Double = 0
    @Published var vitalRecords: [ManualVitalRecord] = []
    @Published var supplements: [SupplementItem] = []
    @Published var experiments: [PersonalExperiment] = []

    // Цели
    @Published var dailyCalorieGoal: Double = 2400
    @Published var dailyProteinGoalG: Double = 150
    @Published var dailyWaterGoalMl: Double = 2500
    @Published var weeklyWorkoutGoal: Int = 4

    // Face ID блокировка
    @Published var isPrivacyLockEnabled: Bool = false
    @Published var isUnlocked: Bool = true

    private let fileURL: URL

    private struct StoreSnapshot: Codable {
        var strengthSessions: [StrengthWorkoutSession]
        var meals: [MealEntry]
        var caffeineLogs: [CaffeineIntakeLog]
        var waterDateKey: String
        var waterTodayMl: Double
        var vitalRecords: [ManualVitalRecord]
        var supplements: [SupplementItem]
        var experiments: [PersonalExperiment]
        var dailyCalorieGoal: Double
        var dailyProteinGoalG: Double
        var dailyWaterGoalMl: Double
        var weeklyWorkoutGoal: Int
        var isPrivacyLockEnabled: Bool
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.fileURL = docs.appendingPathComponent("sport_fitness_nutrition_v1.json")
        load()
        if isPrivacyLockEnabled {
            isUnlocked = false
        }
    }

    // MARK: - Face ID

    func authenticateWithBiometrics() async {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            do {
                let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Доступ к личным данным здоровья и дневнику")
                if success {
                    isUnlocked = true
                }
            } catch {
                // остаётся заблокированным
            }
        } else {
            isUnlocked = true
        }
    }

    // MARK: - Вода и кофеин по времени

    func addWater(ml: Double) {
        waterTodayMl = max(0, waterTodayMl + ml)
        save()
    }

    func addCaffeine(mg: Double, drinkTitle: String) {
        caffeineLogs.insert(CaffeineIntakeLog(time: Date(), mg: mg, drinkTitle: drinkTitle), at: 0)
        save()
    }

    /// Остаточный кофеин в организме к заданному времени (период полувыведения ~5 часов)
    func remainingCaffeineMg(at targetDate: Date) -> Double {
        let halfLifeHours = 5.0
        var total = 0.0
        for log in caffeineLogs {
            let hoursElapsed = targetDate.timeIntervalSince(log.time) / 3600.0
            guard hoursElapsed >= 0 && hoursElapsed <= 30 else { continue }
            total += log.mg * pow(0.5, hoursElapsed / halfLifeHours)
        }
        return total
    }

    // MARK: - Питание и КБЖУ

    func addMeal(_ meal: MealEntry) {
        meals.insert(meal, at: 0)
        save()
    }

    func deleteMeal(_ id: UUID) {
        meals.removeAll { $0.id == id }
        save()
    }

    var todayMeals: [MealEntry] {
        let cal = Calendar.current
        return meals.filter { cal.isDateInToday($0.date) }
    }

    var todayMacros: (calories: Double, protein: Double, fat: Double, carbs: Double) {
        todayMeals.reduce((0, 0, 0, 0)) { acc, m in
            (acc.0 + m.calories, acc.1 + m.proteinG, acc.2 + m.fatG, acc.3 + m.carbsG)
        }
    }

    // MARK: - Силовой журнал и восстановление мышц

    func addStrengthSession(_ session: StrengthWorkoutSession) {
        strengthSessions.insert(session, at: 0)
        save()
    }

    /// Лучший расчётный 1RM по упражнению за всю историю
    func personalRecord1RM(for exerciseName: String) -> Double {
        strengthSessions
            .flatMap(\.exercises)
            .filter { $0.exerciseName.localizedCaseInsensitiveCompare(exerciseName) == .orderedSame }
            .map(\.best1RM)
            .max() ?? 0
    }

    /// Прогресс по упражнению (дата -> лучший рабочий вес)
    func exerciseProgressSeries(for exerciseName: String) -> [DailyDataPoint] {
        strengthSessions
            .sorted { $0.date < $1.date }
            .compactMap { session -> DailyDataPoint? in
                let matched = session.exercises.filter { $0.exerciseName.localizedCaseInsensitiveCompare(exerciseName) == .orderedSame }
                guard let best = matched.map(\.bestWeight).max(), best > 0 else { return nil }
                return DailyDataPoint(date: session.date, value: best)
            }
    }

    /// Процент восстановления каждой мышечной группы (0...100%)
    func muscleRecoveryPercentages() -> [(group: MuscleGroup, percent: Int, hoursLeft: Int)] {
        let now = Date()
        return MuscleGroup.allCases.map { group in
            let lastTrained = strengthSessions
                .filter { s in s.exercises.contains { $0.muscleGroup == group } }
                .map(\.date)
                .max()
            guard let lastTrained else {
                return (group, 100, 0)
            }
            let elapsedHours = now.timeIntervalSince(lastTrained) / 3600.0
            let needed = group.recoveryHoursNeeded
            let pct = min(100, max(10, Int((elapsedHours / needed * 100).rounded())))
            let left = max(0, Int((needed - elapsedHours).rounded()))
            return (group, pct, left)
        }
    }

    // MARK: - Цели, серии (Streak) и сравнение недель

    func currentStreakWeeks(healthWorkouts: [WorkoutSummaryItem]) -> Int {
        let cal = Calendar.current
        let allDates = healthWorkouts.map(\.date) + strengthSessions.map(\.date)
        guard !allDates.isEmpty else { return 0 }

        var streak = 0
        var weekStart = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()

        for _ in 0..<52 {
            let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart
            let count = allDates.filter { $0 >= weekStart && $0 < weekEnd }.count
            if count >= max(1, weeklyWorkoutGoal) {
                streak += 1
                weekStart = cal.date(byAdding: .day, value: -7, to: weekStart) ?? weekStart
            } else {
                break
            }
        }
        return streak
    }

    func compareWeeks(scores: BevelScores, sleepNights: [SleepNight], workouts: [WorkoutSummaryItem]) -> WeekComparisonSummary {
        let cal = Calendar.current
        let now = Date()
        let start7 = cal.date(byAdding: .day, value: -7, to: now) ?? now
        let start14 = cal.date(byAdding: .day, value: -14, to: now) ?? now

        let curDaily = scores.cardioLoad.dailyLoad.filter { $0.date >= start7 }
        let prevDaily = scores.cardioLoad.dailyLoad.filter { $0.date >= start14 && $0.date < start7 }
        let curStrain = curDaily.isEmpty ? 0 : curDaily.map(\.value).reduce(0, +) / Double(curDaily.count)
        let prevStrain = prevDaily.isEmpty ? 0 : prevDaily.map(\.value).reduce(0, +) / Double(prevDaily.count)

        let curNights = sleepNights.suffix(7).filter { !$0.isEmpty }
        let prevNights = sleepNights.prefix(7).filter { !$0.isEmpty }
        let curSleep = curNights.isEmpty ? 0 : curNights.map(\.asleepHours).reduce(0, +) / Double(curNights.count)
        let prevSleep = prevNights.isEmpty ? 0 : prevNights.map(\.asleepHours).reduce(0, +) / Double(prevNights.count)

        let curRecPts = scores.recoveryHistory30d.filter { $0.date >= start7 }
        let prevRecPts = scores.recoveryHistory30d.filter { $0.date >= start14 && $0.date < start7 }
        let curRec = curRecPts.isEmpty ? (scores.recovery ?? 0) : Int(curRecPts.map(\.value).reduce(0, +) / Double(curRecPts.count))
        let prevRec = prevRecPts.isEmpty ? 0 : Int(prevRecPts.map(\.value).reduce(0, +) / Double(prevRecPts.count))

        let allWorkoutDates = workouts.map(\.date) + strengthSessions.map(\.date)
        let curW = allWorkoutDates.filter { $0 >= start7 }.count
        let prevW = allWorkoutDates.filter { $0 >= start14 && $0 < start7 }.count

        return WeekComparisonSummary(
            currentStrainAvg: curStrain,
            previousStrainAvg: prevStrain,
            currentSleepAvg: curSleep,
            previousSleepAvg: prevSleep,
            currentRecoveryAvg: curRec,
            previousRecoveryAvg: prevRec,
            currentWorkoutsCount: curW,
            previousWorkoutsCount: prevW
        )
    }

    // MARK: - Замеры, добавки и эксперименты

    func addVitalRecord(_ record: ManualVitalRecord) {
        vitalRecords.insert(record, at: 0)
        save()
    }

    func toggleSupplementToday(_ id: UUID) {
        let key = todayDateKey()
        guard let idx = supplements.firstIndex(where: { $0.id == id }) else { return }
        if let pos = supplements[idx].takenDates.firstIndex(of: key) {
            supplements[idx].takenDates.remove(at: pos)
        } else {
            supplements[idx].takenDates.append(key)
        }
        save()
    }

    func addSupplement(name: String, dose: String, timeOfDay: String) {
        supplements.append(SupplementItem(name: name, dose: dose, timeOfDay: timeOfDay))
        save()
    }

    func addExperiment(_ exp: PersonalExperiment) {
        experiments.insert(exp, at: 0)
        save()
    }

    // MARK: - Резервная копия (JSON)

    func exportBackupJSON() -> String {
        guard let data = try? Data(contentsOf: fileURL),
              let str = String(data: data, encoding: .utf8) else { return "" }
        return str
    }

    func importBackupJSON(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(StoreSnapshot.self, from: data) else { return false }
        applySnapshot(decoded)
        save()
        return true
    }

    func buildAIExtraContext() -> String {
        let macros = todayMacros
        let strengthSummary = strengthSessions.prefix(4).map { s in
            "- \(s.title) (\(s.date.formatted(date: .abbreviated, time: .omitted))): объём \(Int(s.totalVolumeKg)) кг"
        }.joined(separator: "\n")

        return """
        Питание сегодня: \(Int(macros.calories))/\(Int(dailyCalorieGoal)) ккал, Белок \(Int(macros.protein))/\(Int(dailyProteinGoalG)) г, Жиры \(Int(macros.fat)) г, Углеводы \(Int(macros.carbs)) г.
        Вода сегодня: \(Int(waterTodayMl))/\(Int(dailyWaterGoalMl)) мл.
        Силовые тренировки:
        \(strengthSummary.isEmpty ? "- Записей нет" : strengthSummary)
        """
    }

    private func todayDateKey() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func save() {
        let snap = StoreSnapshot(
            strengthSessions: strengthSessions,
            meals: meals,
            caffeineLogs: caffeineLogs,
            waterDateKey: todayDateKey(),
            waterTodayMl: waterTodayMl,
            vitalRecords: vitalRecords,
            supplements: supplements,
            experiments: experiments,
            dailyCalorieGoal: dailyCalorieGoal,
            dailyProteinGoalG: dailyProteinGoalG,
            dailyWaterGoalMl: dailyWaterGoalMl,
            weeklyWorkoutGoal: weeklyWorkoutGoal,
            isPrivacyLockEnabled: isPrivacyLockEnabled
        )
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: fileURL)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(StoreSnapshot.self, from: data) else {
            // Базовый набор добавок для удобства
            supplements = [
                SupplementItem(name: "Магний глицинат", dose: "400 мг", timeOfDay: "Вечер"),
                SupplementItem(name: "Витамин D3 + K2", dose: "2000 МЕ", timeOfDay: "Утро"),
                SupplementItem(name: "Омега-3", dose: "1000 мг", timeOfDay: "Обед")
            ]
            return
        }
        applySnapshot(decoded)
    }

    private func applySnapshot(_ s: StoreSnapshot) {
        self.strengthSessions = s.strengthSessions
        self.meals = s.meals
        self.caffeineLogs = s.caffeineLogs
        self.waterTodayMl = (s.waterDateKey == todayDateKey()) ? s.waterTodayMl : 0
        self.vitalRecords = s.vitalRecords
        self.supplements = s.supplements
        self.experiments = s.experiments
        self.dailyCalorieGoal = s.dailyCalorieGoal
        self.dailyProteinGoalG = s.dailyProteinGoalG
        self.dailyWaterGoalMl = s.dailyWaterGoalMl
        self.weeklyWorkoutGoal = s.weeklyWorkoutGoal
        self.isPrivacyLockEnabled = s.isPrivacyLockEnabled
    }
}
