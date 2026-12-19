import Foundation
import HealthKit
import Combine

@MainActor
final class HealthKitManager: ObservableObject {
    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let contextDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateStyle = .short
        return f
    }()

    @Published var scores = BevelScores(
        recovery: nil,
        strain: nil,
        sleepScore: nil,
        sleepHours: nil,
        deepSleepHours: nil,
        remSleepHours: nil,
        hrvLatest: nil,
        hrvBaseline: nil,
        rhrLatest: nil,
        rhrBaseline: nil,
        vo2MaxLatest: nil,
        wristTempDelta: nil,
        cardioLoad: CardioLoadStatus(
            acuteLoad7d: 0,
            chronicLoad42d: 0,
            statusTitle: "Сбор данных",
            statusDescription: "Загружаю данные из Apple Health…"
        )
    )
    @Published var sleepNight = SleepNight()
    @Published var sleepNights: [SleepNight] = []
    @Published var workouts: [WorkoutSummaryItem] = []
    @Published var metrics: [HealthMetricItem] = []
    @Published var monitorMetrics: [HealthMetricItem] = []
    @Published var events: [HealthEventItem] = []
    @Published var autoTags: [AutoHealthTag] = []
    @Published var profile = UserBioProfile(
        age: nil,
        biologicalSex: "Не указан",
        weightKg: nil,
        heightCm: nil
    )
    @Published var isAuthorized: Bool = false
    @Published var isLoading: Bool = false
    @Published var lastSyncDate: Date? = nil

    private let healthStore = HKHealthStore()
    private let cacheURL: URL
    private let workoutCacheURL: URL
    private var workoutCache: [UUID: WorkoutSummaryItem] = [:]

    private struct DiskCachePayload: Codable {
        let savedAt: Date
        let scores: BevelScores
        let sleepNight: SleepNight
        let sleepNights: [SleepNight]
        let workouts: [WorkoutSummaryItem]
        let metrics: [HealthMetricItem]
        let monitorMetrics: [HealthMetricItem]
        let events: [HealthEventItem]
        let profile: UserBioProfile
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.cacheURL = docs.appendingPathComponent("sport_health_cache_v2.json")
        self.workoutCacheURL = docs.appendingPathComponent("sport_workouts_cache_v1.json")
        loadWorkoutCache()
        loadFromDiskCache()
    }

    private var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = []
        var quantityIdentifiers: [HKQuantityTypeIdentifier] = [
            .stepCount,
            .flightsClimbed,
            .activeEnergyBurned,
            .restingHeartRate,
            .heartRateVariabilitySDNN,
            .heartRate,
            .respiratoryRate,
            .oxygenSaturation,
            .vo2Max,
            .bodyMass,
            .height,
            .dietaryWater,
            .dietaryEnergyConsumed,
            .dietaryProtein,
            .timeInDaylight,
            .environmentalAudioExposure
        ]
        if #available(iOS 16.0, *) {
            quantityIdentifiers.append(.appleSleepingWristTemperature)
        }
        for id in quantityIdentifiers {
            if let qType = HKQuantityType.quantityType(forIdentifier: id) {
                types.insert(qType)
            }
        }
        if let sleepType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleepType)
        }
        if let mindfulType = HKCategoryType.categoryType(forIdentifier: .mindfulSession) {
            types.insert(mindfulType)
        }
        types.insert(HKObjectType.workoutType())
        if let sexType = HKCharacteristicType.characteristicType(forIdentifier: .biologicalSex) {
            types.insert(sexType)
        }
        if let dobType = HKCharacteristicType.characteristicType(forIdentifier: .dateOfBirth) {
            types.insert(dobType)
        }
        return types
    }

    private var shareTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = []
        let writableIds: [HKQuantityTypeIdentifier] = [
            .dietaryWater,
            .dietaryEnergyConsumed,
            .dietaryProtein,
            .bodyMass
        ]
        for id in writableIds {
            if let q = HKQuantityType.quantityType(forIdentifier: id) {
                types.insert(q)
            }
        }
        if let mindful = HKCategoryType.categoryType(forIdentifier: .mindfulSession) {
            types.insert(mindful)
        }
        return types
    }

    func requestAllAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            isAuthorized = false
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            try await healthStore.requestAuthorization(toShare: shareTypes, read: readTypes)
            isAuthorized = true
            loadProfile()
            await refreshAllData()
        } catch {
            isAuthorized = false
        }
    }

    // MARK: - Двусторонняя запись в Apple Health

    func logWaterToHealthKit(milliliters: Double) async {
        guard let type = HKQuantityType.quantityType(forIdentifier: .dietaryWater), milliliters > 0 else { return }
        let quantity = HKQuantity(unit: .literUnit(with: .milli), doubleValue: milliliters)
        let sample = HKQuantitySample(type: type, quantity: quantity, start: Date(), end: Date())
        try? await healthStore.save(sample)
    }

    func logNutritionToHealthKit(calories: Double, proteinGrams: Double) async {
        let now = Date()
        var samples: [HKSample] = []
        if calories > 0, let calType = HKQuantityType.quantityType(forIdentifier: .dietaryEnergyConsumed) {
            samples.append(HKQuantitySample(type: calType, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: calories), start: now, end: now))
        }
        if proteinGrams > 0, let protType = HKQuantityType.quantityType(forIdentifier: .dietaryProtein) {
            samples.append(HKQuantitySample(type: protType, quantity: HKQuantity(unit: .gram(), doubleValue: proteinGrams), start: now, end: now))
        }
        if !samples.isEmpty {
            try? await healthStore.save(samples)
        }
    }

    func logWeightToHealthKit(kg: Double) async {
        guard let type = HKQuantityType.quantityType(forIdentifier: .bodyMass), kg > 20 else { return }
        let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg), start: Date(), end: Date())
        try? await healthStore.save(sample)
    }

    func logMindfulSessionToHealthKit(start: Date, end: Date) async {
        guard let type = HKCategoryType.categoryType(forIdentifier: .mindfulSession), end > start else { return }
        let sample = HKCategorySample(type: type, value: HKCategoryValue.notApplicable.rawValue, start: start, end: end)
        try? await healthStore.save(sample)
    }

    // MARK: - Основное обновление данных

    func refreshAllData(
        journalContext: [String: (caffeineLate: Bool, lateMeal: Bool, alcohol: Bool, stressHigh: Bool)] = [:],
        todayStrengthVolumeKg: Double = 0
    ) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }

        let now = Date()
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        let start42d = cal.date(byAdding: .day, value: -42, to: startOfToday) ?? now.addingTimeInterval(-42 * 86400)
        let start30d = cal.date(byAdding: .day, value: -30, to: startOfToday) ?? now.addingTimeInterval(-30 * 86400)
        let start15d = cal.date(byAdding: .day, value: -15, to: startOfToday) ?? now.addingTimeInterval(-15 * 86400)

        async let rawWorkouts = fetchHKWorkouts(from: start42d, to: now)
        async let sleepSamples = fetchSleepSamples(from: start15d, to: now)
        async let stepsSeries = fetchDailyStatistics(identifier: .stepCount, unit: .count(), options: .cumulativeSum, from: start30d, to: now)
        async let flightsSeries = fetchDailyStatistics(identifier: .flightsClimbed, unit: .count(), options: .cumulativeSum, from: start30d, to: now)
        async let energySeries = fetchDailyStatistics(identifier: .activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: start42d, to: now)
        async let rhrSeries = fetchDailyStatistics(identifier: .restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), options: .discreteAverage, from: start30d, to: now)
        async let hrvSeries = fetchDailyStatistics(identifier: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), options: .discreteAverage, from: start30d, to: now)
        async let respSeries = fetchDailyStatistics(identifier: .respiratoryRate, unit: HKUnit.count().unitDivided(by: .minute()), options: .discreteAverage, from: start30d, to: now)
        async let spo2Series = fetchDailyStatistics(identifier: .oxygenSaturation, unit: .percent(), options: .discreteAverage, from: start30d, to: now)
        async let vo2Series = fetchDailyStatistics(identifier: .vo2Max, unit: HKUnit(from: "ml/kg*min"), options: .discreteAverage, from: start42d, to: now)
        async let daylightSeries = fetchDailyStatistics(identifier: .timeInDaylight, unit: .minute(), options: .cumulativeSum, from: start30d, to: now)
        async let waterSeries = fetchDailyStatistics(identifier: .dietaryWater, unit: .literUnit(with: .milli), options: .cumulativeSum, from: start30d, to: now)
        async let weightLatest = fetchLatestQuantity(identifier: .bodyMass, unit: .gramUnit(with: .kilo))
        async let heightLatest = fetchLatestQuantity(identifier: .height, unit: .meterUnit(with: .centi))
        async let todayHRSamples = fetchHeartRateSamples(from: startOfToday, to: now)

        var wristTempPoints: [DailyDataPoint] = []
        if #available(iOS 16.0, *) {
            wristTempPoints = await fetchDailyStatistics(identifier: .appleSleepingWristTemperature, unit: .degreeCelsius(), options: .discreteAverage, from: start30d, to: now)
        }

        let hkWorkouts = await rawWorkouts
        let steps = await stepsSeries
        let flights = await flightsSeries
        let energy = await energySeries
        let rhr = await rhrSeries
        let hrv = await hrvSeries
        let resp = await respSeries
        let spo2Raw = await spo2Series
        let spo2 = spo2Raw.map { DailyDataPoint(date: $0.date, value: $0.value * 100.0) }
        let vo2 = await vo2Series
        let daylight = await daylightSeries
        let water = await waterSeries
        let wLatest = await weightLatest
        let hLatest = await heightLatest
        let rawSleep = await sleepSamples
        let hrSamplesToday = await todayHRSamples

        profile.weightKg = wLatest.value ?? profile.weightKg
        profile.heightCm = hLatest.value ?? profile.heightCm

        let hrvStats = computeStats(hrv)
        let rhrStats = computeStats(rhr)
        let respStats = computeStats(resp)
        let spo2Stats = computeStats(spo2)
        let tempStats = computeStats(wristTempPoints)

        // 1. Анализ последних 14 ночей
        var nights: [SleepNight] = (0..<14).reversed().map { offset in
            let dayStart = cal.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday
            let winStart = cal.date(byAdding: .hour, value: -12, to: dayStart) ?? dayStart
            let winEndFull = cal.date(byAdding: .hour, value: 12, to: dayStart) ?? dayStart
            let winEnd = min(winEndFull, now)
            return SleepAnalyzer.analyze(samples: rawSleep, windowStart: winStart, windowEnd: winEnd)
        }

        // Обогащаем последнюю ночь графиком пульса и дыхания во сне
        if var lastNight = nights.last, !lastNight.isEmpty,
           let sStart = lastNight.bedStart, let sEnd = lastNight.bedEnd {
            let nightHR = await fetchHeartRateSamples(from: sStart, to: sEnd)
            let nightResp = await fetchRespiratorySamples(from: sStart, to: sEnd)
            let vitals = buildNightVitals(hrSamples: nightHR, respSamples: nightResp, start: sStart, end: sEnd)
            lastNight.nightVitals = vitals
            lastNight.lowestNightHR = vitals.compactMap(\.heartRate).min()
            let respVals = vitals.compactMap(\.respiratoryRate)
            if !respVals.isEmpty {
                lastNight.avgNightRespRate = respVals.reduce(0, +) / Double(respVals.count)
            }
            nights[nights.count - 1] = lastNight
        }

        let lastNight = nights.last ?? SleepNight()
        sleepNights = nights
        sleepNight = lastNight
        let hasSleep = !lastNight.isEmpty
        let sleepScoreValue: Int? = hasSleep ? SleepAnalyzer.score(for: lastNight) : nil

        // 2. Ночной HRV и ночной пульс для точного восстановления
        var nocturnalHRV: Double? = nil
        var nocturnalRHR: Double? = nil
        if hasSleep, let sStart = lastNight.bedStart, let sEnd = lastNight.bedEnd {
            nocturnalHRV = await fetchAverageQuantityInWindow(identifier: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), start: sStart, end: sEnd)
            let nightHRs = lastNight.nightVitals.compactMap(\.heartRate)
            if !nightHRs.isEmpty {
                let sorted = nightHRs.sorted()
                nocturnalRHR = sorted[max(0, Int(Double(sorted.count) * 0.20))]
            }
        }

        let effectiveHRV = nocturnalHRV ?? hrvStats.latest
        let effectiveRHR = nocturnalRHR ?? rhrStats.latest

        let recoveryValue: Int? = computeRecoveryScore(
            hrvLatest: effectiveHRV,
            hrvBaseline: hrvStats.mean,
            hrvStdDev: hrvStats.stdDev,
            rhrLatest: effectiveRHR,
            rhrBaseline: rhrStats.mean,
            rhrStdDev: rhrStats.stdDev,
            sleepScore: sleepScoreValue
        )

        // 3. Детализированные тренировки с кэшем по UUID
        let resolvedWorkouts = await resolveWorkoutsWithCache(hkWorkouts: hkWorkouts, restingHR: rhrStats.mean ?? 60)
        workouts = resolvedWorkouts

        // 4. Реалистичная дневная нагрузка (0...21) в стиле Bevel
        let todayStepsVal = steps.last(where: { cal.isDateInToday($0.date) })?.value
        let todayFlightsVal = flights.last(where: { cal.isDateInToday($0.date) })?.value
        let todayCaloriesVal = energy.last(where: { cal.isDateInToday($0.date) })?.value
        let todayWorkouts = resolvedWorkouts.filter { cal.isDateInToday($0.date) }

        let computedStrain = computeDailyStrain(
            hrSamples: hrSamplesToday,
            todayWorkouts: todayWorkouts,
            steps: todayStepsVal,
            flights: todayFlightsVal,
            activeCalories: todayCaloriesVal,
            strengthVolumeKg: todayStrengthVolumeKg,
            restingHR: rhrStats.mean ?? 60,
            now: now
        )

        let cardio = computeCardioLoadFromResolved(
            workouts: resolvedWorkouts,
            energySeries: energy,
            startOfToday: startOfToday
        )

        let tempDelta: Double? = {
            guard let latest = tempStats.latest, let mean = tempStats.mean else { return nil }
            return latest - mean
        }()

        // 5. Тренд восстановления за 30 дней
        let recovery30d = buildRecoveryHistory30d(
            hrvSeries: hrv,
            hrvStats: hrvStats,
            rhrSeries: rhr,
            rhrStats: rhrStats
        )

        // 6. Регулярность сна, долг сна и умный будильник
        let regularity = computeSleepRegularity(nights: nights, todayStrain: computedStrain ?? 8.0)

        // 7. Раннее предупреждение о болезни
        let illness = evaluateIllnessWarning(
            tempDelta: tempDelta,
            rhrLatest: effectiveRHR,
            rhrMean: rhrStats.mean,
            rhrStd: rhrStats.stdDev,
            respLatest: lastNight.avgNightRespRate ?? respStats.latest,
            respMean: respStats.mean,
            respStd: respStats.stdDev
        )

        // 8. Индикатор стресса в течение дня
        let stressSeries = computeDaytimeStress(
            hrSamples: hrSamplesToday,
            restingHR: effectiveRHR ?? rhrStats.mean ?? 60
        )

        // 9. Режим «Поездка»
        let travelInfo = detectTravelTimezoneShift(rawSamples: rawSleep)

        // 10. Объяснения «Почему так?» для каждой главной цифры
        let yKey = dateKey(for: cal.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday)
        let yesterdayFactors = journalContext[yKey]

        let whyRecovery = buildWhyRecoveryReasons(
            recovery: recoveryValue,
            hrvLatest: effectiveHRV,
            hrvBase: hrvStats.mean,
            rhrLatest: effectiveRHR,
            rhrBase: rhrStats.mean,
            sleepNight: lastNight,
            yesterdayFactors: yesterdayFactors
        )
        let whyStrain = buildWhyStrainReasons(
            strain: computedStrain,
            steps: todayStepsVal,
            flights: todayFlightsVal,
            calories: todayCaloriesVal,
            todayWorkouts: todayWorkouts
        )
        let whySleep = buildWhySleepReasons(
            night: lastNight,
            yesterdayFactors: yesterdayFactors
        )

        let advice = buildTrainingAdvice(recovery: recoveryValue, cardio: cardio, illness: illness)

        scores = BevelScores(
            recovery: recoveryValue,
            strain: computedStrain,
            sleepScore: sleepScoreValue,
            sleepHours: hasSleep ? lastNight.asleepHours : nil,
            deepSleepHours: hasSleep ? lastNight.deepHours : nil,
            remSleepHours: hasSleep ? lastNight.remHours : nil,
            hrvLatest: effectiveHRV,
            hrvBaseline: hrvStats.mean,
            rhrLatest: effectiveRHR,
            rhrBaseline: rhrStats.mean,
            vo2MaxLatest: vo2.last?.value,
            wristTempDelta: tempDelta,
            cardioLoad: cardio,
            coreSleepHours: lastNight.coreHours,
            awakeMinutes: lastNight.awakeMinutes,
            sleepEfficiency: lastNight.efficiency,
            stepsToday: todayStepsVal.map { Int($0) },
            flightsClimbedToday: todayFlightsVal.map { Int($0) },
            activeCaloriesToday: todayCaloriesVal,
            recoveryHistory30d: recovery30d,
            todayTrainingAdvice: advice,
            whyRecoveryReasons: whyRecovery,
            whyStrainReasons: whyStrain,
            whySleepReasons: whySleep,
            sleepRegularity: regularity,
            illnessWarning: illness,
            daytimeStressSeries: stressSeries,
            currentStressScore: stressSeries.last?.stressScore,
            travelModeActive: travelInfo.isTravel,
            travelTimezoneOffsetHours: travelInfo.offsetHours
        )

        buildMetricsArrays(
            resp: resp, respStats: respStats,
            rhr: rhr, rhrStats: rhrStats,
            hrv: hrv, hrvStats: hrvStats,
            spo2: spo2, spo2Stats: spo2Stats,
            wristTempPoints: wristTempPoints, tempStats: tempStats,
            vo2: vo2, steps: steps, flights: flights,
            energy: energy, water: water, wLatest: wLatest,
            daylight: daylight, resolvedWorkouts: resolvedWorkouts,
            lastNight: lastNight, now: now, cal: cal
        )

        lastSyncDate = now
        saveToDiskCache()
    }

    // MARK: - Алгоритмы восстановления и реалистичной нагрузки (в стиле Bevel)

    private func computeRecoveryScore(
        hrvLatest: Double?,
        hrvBaseline: Double?,
        hrvStdDev: Double,
        rhrLatest: Double?,
        rhrBaseline: Double?,
        rhrStdDev: Double,
        sleepScore: Int?
    ) -> Int? {
        guard hrvLatest != nil || rhrLatest != nil else { return nil }

        var components: [(value: Double, weight: Double)] = []

        if let latest = hrvLatest {
            let base = hrvBaseline ?? latest
            let sd = max(hrvStdDev, 6.0)
            let z = (latest - base) / sd
            let score = min(100.0, max(5.0, 68.0 + z * 22.0))
            components.append((score, 0.55))
        }

        if let latest = rhrLatest {
            let base = rhrBaseline ?? latest
            let sd = max(rhrStdDev, 2.5)
            let z = (base - latest) / sd
            let score = min(100.0, max(5.0, 68.0 + z * 22.0))
            components.append((score, 0.30))
        }

        if let sleep = sleepScore {
            components.append((Double(sleep), 0.15))
        }

        let totalWeight = components.reduce(0) { $0 + $1.weight }
        guard totalWeight > 0 else { return nil }
        let weighted = components.reduce(0) { $0 + $1.value * $1.weight } / totalWeight
        return min(100, max(1, Int(weighted.rounded())))
    }

    private func computeDailyStrain(
        hrSamples: [HKQuantitySample],
        todayWorkouts: [WorkoutSummaryItem],
        steps: Double?,
        flights: Double?,
        activeCalories: Double?,
        strengthVolumeKg: Double,
        restingHR: Double,
        now: Date
    ) -> Double? {
        let hasHR = hrSamples.count >= 2
        let hasMovement = (steps ?? 0) > 0 || (flights ?? 0) > 0 || (activeCalories ?? 0) > 0 || !todayWorkouts.isEmpty || strengthVolumeKg > 0
        guard hasHR || hasMovement else { return nil }

        let age = Double(profile.age ?? 25)
        let maxHR = max(150.0, 208.0 - 0.7 * age)
        let rest = min(max(restingHR, 35), 90)
        let reserve = max(maxHR - rest, 40)
        let isFemale = profile.biologicalSex == "Женский"

        var cardiosum = 0.0
        if hasHR {
            let unit = HKUnit.count().unitDivided(by: .minute())
            for (i, sample) in hrSamples.enumerated() {
                let bpm = sample.quantity.doubleValue(for: unit)
                let nextStart = i + 1 < hrSamples.count ? hrSamples[i + 1].startDate : now
                let dtSec = min(max(nextStart.timeIntervalSince(sample.startDate), 1), 180)
                let dtMin = dtSec / 60.0

                let pctMax = bpm / maxHR
                guard pctMax >= 0.58 else { continue }

                let hrr = min(max((bpm - rest) / reserve, 0.05), 1.05)
                let zoneMultiplier: Double = {
                    if pctMax >= 0.90 { return 1.85 }
                    if pctMax >= 0.80 { return 1.45 }
                    if pctMax >= 0.70 { return 1.15 }
                    return 0.85
                }()
                let sexFactor = isFemale ? 0.92 : 1.0
                cardiosum += dtMin * pow(hrr, 1.55) * zoneMultiplier * sexFactor * 2.2
            }
        }

        let workoutCardioFromItems = todayWorkouts.reduce(0.0) { partial, w in
            let baseFromTRIMP = w.trimpScore * 0.45
            let durationBoost = (w.durationMinutes / 60.0) * (w.calories / 250.0) * 6.0
            return partial + max(baseFromTRIMP, durationBoost)
        }
        let totalCardioPoints = max(cardiosum, workoutCardioFromItems * 0.85 + cardiosum * 0.35)

        let stepPts = min(22.0, ((steps ?? 0) / 10_000.0) * 11.0)
        let flightPts = min(8.0, (flights ?? 0) * 0.65)
        let calPts = min(28.0, (activeCalories ?? 0) / 32.0)
        let backgroundPoints = max(calPts, stepPts + flightPts * 0.5)

        let strengthPoints = min(20.0, strengthVolumeKg / 600.0)

        let effectivePoints = totalCardioPoints + backgroundPoints * 0.65 + strengthPoints * 0.75
        let strain = 21.0 * (1.0 - exp(-effectivePoints / 42.0))
        return min(21.0, max(0.0, strain))
    }

    private func computeCardioLoadFromResolved(
        workouts: [WorkoutSummaryItem],
        energySeries: [DailyDataPoint],
        startOfToday: Date
    ) -> CardioLoadStatus {
        let cal = Calendar.current
        let age = Double(profile.age ?? 25)
        let maxHR = max(150.0, 208.0 - 0.7 * age)

        var workoutPointsByDay: [Date: Double] = [:]
        var zoneMinutes7d = [Int](repeating: 0, count: 5)
        let sevenDaysAgo = cal.date(byAdding: .day, value: -7, to: startOfToday.addingTimeInterval(86400)) ?? startOfToday

        for w in workouts {
            let day = cal.startOfDay(for: w.date)
            let sessionLoad = max(w.trimpScore * 0.85, (w.calories / 18.0) + (w.durationMinutes * 0.25))
            workoutPointsByDay[day, default: 0] += sessionLoad
            if w.date >= sevenDaysAgo {
                for i in 0..<min(5, w.zoneMinutes.count) {
                    zoneMinutes7d[i] += w.zoneMinutes[i]
                }
            }
        }

        var energyByDay: [Date: Double] = [:]
        for p in energySeries {
            energyByDay[cal.startOfDay(for: p.date)] = p.value
        }

        var rawDaily: [(date: Date, load: Double)] = []
        for offset in (0..<42).reversed() {
            let day = cal.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday
            let wLoad = workoutPointsByDay[day] ?? 0
            let eCal = energyByDay[day] ?? 0
            let dailyLoad = wLoad + min(18.0, eCal / 45.0)
            rawDaily.append((day, dailyLoad))
        }

        let alphaATL = 1.0 - exp(-1.0 / 7.0)
        let alphaCTL = 1.0 - exp(-1.0 / 42.0)

        var atl = rawDaily.first?.load ?? 0
        var ctl = rawDaily.first?.load ?? 0
        var dailyPoints: [DailyDataPoint] = []

        for (idx, item) in rawDaily.enumerated() {
            if idx == 0 {
                atl = item.load
                ctl = item.load
            } else {
                atl = alphaATL * item.load + (1.0 - alphaATL) * atl
                ctl = alphaCTL * item.load + (1.0 - alphaCTL) * ctl
            }
            dailyPoints.append(DailyDataPoint(date: item.date, value: item.load))
        }

        var weekly: [DailyDataPoint] = []
        for week in 0..<6 {
            let slice = dailyPoints[(week * 7)..<(week * 7 + 7)]
            weekly.append(DailyDataPoint(date: slice.first!.date, value: slice.map(\.value).reduce(0, +)))
        }

        var status = evaluateCardioLoad(atl: atl, ctl: ctl)
        status.dailyLoad = dailyPoints
        status.weeklyLoad = weekly
        status.zoneMinutes = zoneMinutes7d
        status.maxHR = maxHR
        return status
    }

    private func evaluateCardioLoad(atl: Double, ctl: Double) -> CardioLoadStatus {
        guard ctl > 1.0 else {
            return CardioLoadStatus(
                acuteLoad7d: atl,
                chronicLoad42d: ctl,
                statusTitle: "Сбор данных",
                statusDescription: "Тренируйтесь с часами или фиксируйте активность, чтобы приложение точнее считало базовую и острую нагрузку."
            )
        }
        let ratio = atl / ctl
        var status: CardioLoadStatus
        if ratio < 0.8 {
            status = CardioLoadStatus(acuteLoad7d: atl, chronicLoad42d: ctl, statusTitle: "Недостаток нагрузки", statusDescription: "Текущая нагрузка ниже вашей базовой формы. Отличный момент для плавного добавления объёма.")
        } else if ratio <= 1.3 {
            status = CardioLoadStatus(acuteLoad7d: atl, chronicLoad42d: ctl, statusTitle: "Результативность", statusDescription: "Оптимальный баланс острой и базовой нагрузки: организм успевает адаптироваться и расти.")
        } else if ratio <= 1.5 {
            status = CardioLoadStatus(acuteLoad7d: atl, chronicLoad42d: ctl, statusTitle: "Пиковая нагрузка", statusDescription: "Повышенная тренировочная нагрузка. Следите за сном, ВСР и пульсом покоя.")
        } else {
            status = CardioLoadStatus(acuteLoad7d: atl, chronicLoad42d: ctl, statusTitle: "Перегрузка", statusDescription: "Резкий рост нагрузки относительно базы. Лучше снизить интенсивность или сделать день восстановления.")
        }
        status.ratio = ratio
        return status
    }

    private func buildRecoveryHistory30d(
        hrvSeries: [DailyDataPoint],
        hrvStats: SeriesStats,
        rhrSeries: [DailyDataPoint],
        rhrStats: SeriesStats
    ) -> [DailyDataPoint] {
        let cal = Calendar.current
        var hrvMap: [Date: Double] = [:]
        for p in hrvSeries { hrvMap[cal.startOfDay(for: p.date)] = p.value }
        var rhrMap: [Date: Double] = [:]
        for p in rhrSeries { rhrMap[cal.startOfDay(for: p.date)] = p.value }

        let allDays = Set(hrvMap.keys).union(rhrMap.keys).sorted()
        return allDays.compactMap { day in
            guard let rec = computeRecoveryScore(
                hrvLatest: hrvMap[day],
                hrvBaseline: hrvStats.mean,
                hrvStdDev: hrvStats.stdDev,
                rhrLatest: rhrMap[day],
                rhrBaseline: rhrStats.mean,
                rhrStdDev: rhrStats.stdDev,
                sleepScore: nil
            ) else { return nil }
            return DailyDataPoint(date: day, value: Double(rec))
        }
    }

    private func computeSleepRegularity(nights: [SleepNight], todayStrain: Double) -> SleepRegularityStats? {
        let valid = nights.filter { !$0.isEmpty && $0.bedStart != nil && $0.bedEnd != nil }
        guard valid.count >= 2 else { return nil }

        let cal = Calendar.current
        func minutesFromMidnight(_ date: Date) -> Double {
            let h = Double(cal.component(.hour, from: date))
            let m = Double(cal.component(.minute, from: date))
            var mins = h * 60 + m
            if mins < 12 * 60 { mins += 24 * 60 }
            return mins
        }

        let bedMins = valid.compactMap { $0.bedStart.map(minutesFromMidnight) }
        let wakeMins = valid.compactMap { $0.bedEnd.map(minutesFromMidnight) }

        let bedSpread = Int((bedMins.max() ?? 0) - (bedMins.min() ?? 0))
        let wakeSpread = Int((wakeMins.max() ?? 0) - (wakeMins.min() ?? 0))

        let avgSpread = Double(bedSpread + wakeSpread) / 2.0
        let regScore = min(100, max(15, Int((100.0 - max(0, avgSpread - 20) * 0.65).rounded())))

        let last7 = valid.suffix(7)
        let targetTotal = Double(last7.count) * 8.0
        let actualTotal = last7.map(\.asleepHours).reduce(0, +)
        let debt = max(0, targetTotal - actualTotal)

        let avgWake = wakeMins.reduce(0, +) / Double(max(1, wakeMins.count))
        let extraMinutes = min(55.0, debt * 12.0 + max(0, todayStrain - 10.0) * 2.5)
        let neededSleepMinutes = 8.0 * 60.0 + extraMinutes
        let recBedMinutes = avgWake - neededSleepMinutes

        let startOfToday = cal.startOfDay(for: Date())
        let recBed = cal.date(byAdding: .minute, value: Int(recBedMinutes), to: startOfToday)
        let recWake = cal.date(byAdding: .minute, value: Int(avgWake), to: startOfToday)

        let explanation: String
        if bedSpread > 75 {
            explanation = "Разброс отхода ко сну \(bedSpread) мин — это снижает глубину восстановления сильнее, чем недосып."
        } else if debt >= 1.5 {
            explanation = String(format: "Накоплен долг сна %.1f ч. Лягте сегодня на 30–40 минут раньше обычного.", debt)
        } else {
            explanation = "Режим стабильный (разброс \(bedSpread) мин). Циркадные ритмы работают синхронно."
        }

        return SleepRegularityStats(
            bedtimeSpreadMinutes: bedSpread,
            wakeSpreadMinutes: wakeSpread,
            regularityScore: regScore,
            sleepDebtHours: debt,
            recommendedBedtime: recBed,
            recommendedWakeTime: recWake,
            explanation: explanation
        )
    }

    private func evaluateIllnessWarning(
        tempDelta: Double?,
        rhrLatest: Double?,
        rhrMean: Double?,
        rhrStd: Double,
        respLatest: Double?,
        respMean: Double?,
        respStd: Double
    ) -> IllnessWarningStatus? {
        var signals: [String] = []

        if let td = tempDelta, td >= 0.35 {
            signals.append(String(format: "Температура запястья +%.2f°C к норме", td))
        }
        if let rhr = rhrLatest, let mean = rhrMean, (rhr - mean) >= max(4.0, rhrStd * 1.4) {
            signals.append(String(format: "Пульс покоя выше нормы на +%.0f уд/мин", rhr - mean))
        }
        if let resp = respLatest, let mean = respMean, (resp - mean) >= max(1.3, respStd * 1.3) {
            signals.append(String(format: "Дыхание во сне чаще на +%.1f вд/мин", resp - mean))
        }

        guard signals.count >= 2 else { return nil }
        return IllnessWarningStatus(
            isTriggered: true,
            severityTitle: "Повышенная нагрузка на иммунитет",
            explanation: "Одновременно отклонились \(signals.count) маркера. Возможно, организм борется с вирусом или сильным недовосстановлением — сегодня лучше выбрать отдых и тёплое питьё.",
            deviatedSignals: signals
        )
    }

    private func computeDaytimeStress(hrSamples: [HKQuantitySample], restingHR: Double) -> [DailyStressPoint] {
        guard hrSamples.count >= 4 else { return [] }
        let cal = Calendar.current
        let unit = HKUnit.count().unitDivided(by: .minute())

        var byHour: [Date: [Double]] = [:]
        for s in hrSamples {
            let comps = cal.dateComponents([.year, .month, .day, .hour], from: s.startDate)
            if let hourDate = cal.date(from: comps) {
                byHour[hourDate, default: []].append(s.quantity.doubleValue(for: unit))
            }
        }

        return byHour.keys.sorted().map { hour in
            let vals = byHour[hour] ?? [restingHR]
            let avg = vals.reduce(0, +) / Double(vals.count)
            let delta = max(0, avg - restingHR)
            let stress = min(100, max(5, Int((delta * 1.8).rounded())))
            return DailyStressPoint(date: hour, stressScore: stress, heartRate: avg)
        }
    }

    private func detectTravelTimezoneShift(rawSamples: [RawSleepSample]) -> (isTravel: Bool, offsetHours: Int) {
        let currentOffset = TimeZone.current.secondsFromGMT() / 3600
        let recent = rawSamples.suffix(20)
        guard recent.count >= 6 else { return (false, 0) }
        let cal = Calendar.current
        let hours = recent.map { cal.component(.hour, from: $0.start) }
        if let minH = hours.min(), let maxH = hours.max(), (maxH - minH) >= 5 && (maxH - minH) <= 14 {
            return (true, currentOffset)
        }
        return (false, 0)
    }

    // MARK: - Объяснения «Почему так?» и прогноз тренировки

    private func buildWhyRecoveryReasons(
        recovery: Int?,
        hrvLatest: Double?,
        hrvBase: Double?,
        rhrLatest: Double?,
        rhrBase: Double?,
        sleepNight: SleepNight,
        yesterdayFactors: (caffeineLate: Bool, lateMeal: Bool, alcohol: Bool, stressHigh: Bool)?
    ) -> [String] {
        guard let recovery else {
            return ["Недостаточно данных ночного HRV и пульса покоя в Apple Health за прошлую ночь."]
        }
        var reasons: [String] = []
        if let hrv = hrvLatest, let base = hrvBase, base > 0 {
            let pct = Int(((hrv - base) / base * 100).rounded())
            if abs(pct) >= 3 {
                reasons.append("Ночной HRV \(Int(hrv)) мс (\(pct >= 0 ? "+" : "")\(pct)% к вашей норме \(Int(base)) мс)")
            } else {
                reasons.append("Ночной HRV стабилен (\(Int(hrv)) мс, в пределах вашей нормы)")
            }
        }
        if let rhr = rhrLatest, let base = rhrBase {
            let diff = Int((rhr - base).rounded())
            if abs(diff) >= 2 {
                reasons.append("Пульс покоя \(Int(rhr)) уд/мин (\(diff > 0 ? "выше" : "ниже") нормы на \(abs(diff)) уд/мин)")
            }
        }
        if !sleepNight.isEmpty {
            if sleepNight.latencyMinutes >= 25 {
                reasons.append("Долгое засыпание: \(Int(sleepNight.latencyMinutes)) мин")
            }
            if sleepNight.hasStageData && sleepNight.share(sleepNight.deepSeconds) < 0.13 {
                reasons.append("Мало глубокого сна (\(Int(sleepNight.share(sleepNight.deepSeconds) * 100))% при норме 13–23%)")
            }
        }
        if let f = yesterdayFactors {
            if f.caffeineLate { reasons.append("Вчера был кофеин после 15:00 — это могло снизить HRV и глубокий сон") }
            if f.lateMeal { reasons.append("Вчера был поздний ужин — пульс ночью снижался медленнее") }
            if f.alcohol { reasons.append("Вчера отмечен алкоголь — сильный фактор падения восстановления") }
            if f.stressHigh { reasons.append("Вчера был высокий уровень стресса") }
        }
        if reasons.isEmpty {
            reasons.append(recovery >= 67 ? "Все ночные биомаркеры и сон в оптимальном балансе." : "Умеренное отклонение ночных показателей от вашей 30-дневной базы.")
        }
        return reasons
    }

    private func buildWhyStrainReasons(
        strain: Double?,
        steps: Double?,
        flights: Double?,
        calories: Double?,
        todayWorkouts: [WorkoutSummaryItem]
    ) -> [String] {
        guard strain != nil else {
            return ["За сегодня ещё не зафиксированы шаги, пульс или тренировки в Apple Health."]
        }
        var reasons: [String] = []
        if !todayWorkouts.isEmpty {
            let names = todayWorkouts.map { "\($0.activityName) (\(Int($0.durationMinutes)) мин)" }.joined(separator: ", ")
            reasons.append("Тренировки сегодня: \(names)")
        }
        if let s = steps, s > 0 {
            reasons.append("Пройдено \(Int(s)) шагов")
        }
        if let fl = flights, fl > 0 {
            reasons.append("Подъём по лестнице: \(Int(fl)) этажей")
        }
        if let cal = calories, cal > 0 {
            reasons.append("Активный расход: \(Int(cal)) ккал")
        }
        return reasons.isEmpty ? ["Фоновая дневная активность по пульсу."] : reasons
    }

    private func buildWhySleepReasons(
        night: SleepNight,
        yesterdayFactors: (caffeineLate: Bool, lateMeal: Bool, alcohol: Bool, stressHigh: Bool)?
    ) -> [String] {
        guard !night.isEmpty else {
            return ["За прошлую ночь нет записей сна в Apple Health."]
        }
        var reasons: [String] = [
            "Общий сон \(SleepFormat.duration(night.asleepHours)), эффективность \(Int((night.efficiency * 100).rounded()))%"
        ]
        if night.hasStageData {
            reasons.append("Глубокий сон: \(SleepFormat.duration(night.deepHours)) (\(Int(night.share(night.deepSeconds) * 100))%), REM: \(SleepFormat.duration(night.remHours)) (\(Int(night.share(night.remSeconds) * 100))%)")
        }
        if let lowHR = night.lowestNightHR {
            reasons.append("Минимальный ночной пульс: \(Int(lowHR.rounded())) уд/мин")
        }
        if let f = yesterdayFactors {
            if f.caffeineLate { reasons.append("Кофеин после 15:00 мог сократить фазу глубокого сна") }
            if f.lateMeal { reasons.append("Поздний приём пищи повысил ночной пульс") }
        }
        return reasons
    }

    private func buildTrainingAdvice(recovery: Int?, cardio: CardioLoadStatus, illness: IllnessWarningStatus?) -> String {
        if let illness, illness.isTriggered {
            return "Сегодня лучше полный отдых или лёгкая прогулка: биомаркеры показывают перегрузку организма."
        }
        guard let recovery else {
            return "Наденьте часы на ночь и день, чтобы получить персональный прогноз нагрузки."
        }
        if recovery >= 75 && cardio.ratio <= 1.35 {
            return "Отличная готовность (\(recovery)%): сегодня можно провести интенсивную или силовую тренировку."
        } else if recovery >= 45 {
            return "Умеренная готовность (\(recovery)%): оптимальна аэробная тренировка в 2-й зоне или техническая работа."
        } else {
            return "Низкое восстановление (\(recovery)%): сегодня лучше лёгкая растяжка, мобильность или день отдыха."
        }
    }

    // MARK: - Кэширование тренировок и диска

    private func resolveWorkoutsWithCache(hkWorkouts: [HKWorkout], restingHR: Double) async -> [WorkoutSummaryItem] {
        let age = Double(profile.age ?? 25)
        let maxHR = max(150.0, 208.0 - 0.7 * age)
        let rest = min(max(restingHR, 35), 90)
        let reserve = max(maxHR - rest, 40)
        let isFemale = profile.biologicalSex == "Женский"
        let hrUnit = HKUnit.count().unitDivided(by: .minute())

        var result: [WorkoutSummaryItem] = []
        var cacheChanged = false

        for w in hkWorkouts {
            if let cached = workoutCache[w.uuid] {
                result.append(cached)
                continue
            }

            let samples = await fetchHeartRateSamples(from: w.startDate, to: w.endDate)
            var trimp = 0.0
            var zoneSeconds = [Double](repeating: 0, count: 5)
            var hrValues: [Double] = []
            var series: [DailyDataPoint] = []

            if samples.count >= 2 {
                let step = max(1, samples.count / 45)
                for (i, sample) in samples.enumerated() {
                    let bpm = sample.quantity.doubleValue(for: hrUnit)
                    hrValues.append(bpm)
                    if i % step == 0 {
                        series.append(DailyDataPoint(date: sample.startDate, value: bpm))
                    }
                    let nextStart = i + 1 < samples.count ? samples[i + 1].startDate : w.endDate
                    let dt = min(max(nextStart.timeIntervalSince(sample.startDate), 1), 60)
                    let hrr = min(max((bpm - rest) / reserve, 0), 1)
                    let weight = isFemale ? 0.86 * exp(1.67 * hrr) : 0.64 * exp(1.92 * hrr)
                    trimp += (dt / 60.0) * hrr * weight

                    let pct = bpm / maxHR
                    let zone = pct >= 0.90 ? 4 : pct >= 0.80 ? 3 : pct >= 0.70 ? 2 : pct >= 0.60 ? 1 : 0
                    zoneSeconds[zone] += dt
                }
            } else {
                let hrr = 0.55
                let weight = isFemale ? 0.86 * exp(1.67 * hrr) : 0.64 * exp(1.92 * hrr)
                trimp = (w.duration / 60.0) * hrr * weight
            }

            let avgHR = hrValues.isEmpty ? nil : hrValues.reduce(0, +) / Double(hrValues.count)
            let maxHRWorkout = hrValues.max()
            let item = WorkoutSummaryItem(
                id: w.uuid,
                activityName: Self.workoutName(w.workoutActivityType),
                durationMinutes: w.duration / 60.0,
                calories: w.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0,
                startDate: w.startDate,
                date: w.endDate,
                avgHeartRate: avgHR,
                maxHeartRate: maxHRWorkout,
                trimpScore: trimp,
                zoneMinutes: zoneSeconds.map { Int(($0 / 60.0).rounded()) },
                heartRateSeries: series
            )
            workoutCache[w.uuid] = item
            result.append(item)
            cacheChanged = true
        }

        if cacheChanged {
            saveWorkoutCache()
        }
        return result
    }

    private func buildNightVitals(hrSamples: [HKQuantitySample], respSamples: [HKQuantitySample], start: Date, end: Date) -> [NightVitalPoint] {
        let total = end.timeIntervalSince(start)
        guard total > 600 else { return [] }
        let buckets = 24
        let step = total / Double(buckets)
        let hrUnit = HKUnit.count().unitDivided(by: .minute())

        var points: [NightVitalPoint] = []
        for i in 0..<buckets {
            let bStart = start.addingTimeInterval(Double(i) * step)
            let bEnd = bStart.addingTimeInterval(step)
            let hrs = hrSamples.filter { $0.startDate >= bStart && $0.startDate < bEnd }.map { $0.quantity.doubleValue(for: hrUnit) }
            let resps = respSamples.filter { $0.startDate >= bStart && $0.startDate < bEnd }.map { $0.quantity.doubleValue(for: hrUnit) }
            let avgHR = hrs.isEmpty ? nil : hrs.reduce(0, +) / Double(hrs.count)
            let avgResp = resps.isEmpty ? nil : resps.reduce(0, +) / Double(resps.count)
            if avgHR != nil || avgResp != nil {
                points.append(NightVitalPoint(date: bStart, heartRate: avgHR, respiratoryRate: avgResp))
            }
        }
        return points
    }

    private func buildMetricsArrays(
        resp: [DailyDataPoint], respStats: SeriesStats,
        rhr: [DailyDataPoint], rhrStats: SeriesStats,
        hrv: [DailyDataPoint], hrvStats: SeriesStats,
        spo2: [DailyDataPoint], spo2Stats: SeriesStats,
        wristTempPoints: [DailyDataPoint], tempStats: SeriesStats,
        vo2: [DailyDataPoint], steps: [DailyDataPoint], flights: [DailyDataPoint],
        energy: [DailyDataPoint], water: [DailyDataPoint],
        wLatest: (value: Double?, date: Date?),
        daylight: [DailyDataPoint], resolvedWorkouts: [WorkoutSummaryItem],
        lastNight: SleepNight, now: Date, cal: Calendar
    ) {
        let respItem = HealthMetricItem(
            id: "resp_rate",
            title: "Частота дыхания",
            subtitle: "Среднее во сне",
            icon: "lungs.fill",
            category: .respiratory,
            unitString: "вд/мин",
            latestValue: lastNight.avgNightRespRate ?? respStats.latest,
            latestDate: resp.last?.date,
            baselineMin: respStats.mean.map { max(8, $0 - max(respStats.stdDev, 1.2)) },
            baselineMax: respStats.mean.map { $0 + max(respStats.stdDev, 1.2) },
            average14Days: meanLast(resp, days: 14),
            history30Days: resp,
            isPrivateLocalOnly: false
        )

        let rhrItem = HealthMetricItem(
            id: "resting_hr",
            title: "Пульс в покое",
            subtitle: "Ночной и базовый ритм",
            icon: "heart.fill",
            category: .heart,
            unitString: "уд/мин",
            latestValue: scores.rhrLatest,
            latestDate: rhr.last?.date,
            baselineMin: rhrStats.mean.map { max(35, $0 - max(rhrStats.stdDev, 3.0)) },
            baselineMax: rhrStats.mean.map { $0 + max(rhrStats.stdDev, 3.0) },
            average14Days: meanLast(rhr, days: 14),
            history30Days: rhr,
            isPrivateLocalOnly: false
        )

        let hrvItem = HealthMetricItem(
            id: "hrv_sdnn",
            title: "ВСР (HRV)",
            subtitle: "Ночное окно восстановления",
            icon: "waveform.path.ecg",
            category: .heart,
            unitString: "мс",
            latestValue: scores.hrvLatest,
            latestDate: hrv.last?.date,
            baselineMin: hrvStats.mean.map { max(10, $0 - max(hrvStats.stdDev, 8.0)) },
            baselineMax: hrvStats.mean.map { $0 + max(hrvStats.stdDev, 8.0) },
            average14Days: meanLast(hrv, days: 14),
            history30Days: hrv,
            isPrivateLocalOnly: false
        )

        let spo2Item = HealthMetricItem(
            id: "spo2",
            title: "Кислород (SpO2)",
            subtitle: "Насыщение крови",
            icon: "drop.fill",
            category: .respiratory,
            unitString: "%",
            latestValue: spo2Stats.latest,
            latestDate: spo2.last?.date,
            baselineMin: 95.0,
            baselineMax: 100.0,
            average14Days: meanLast(spo2, days: 14),
            history30Days: spo2,
            isPrivateLocalOnly: false
        )

        let tempItem = HealthMetricItem(
            id: "wrist_temp",
            title: "Температура запястья",
            subtitle: "Ночное отклонение",
            icon: "thermometer.medium",
            category: .body,
            unitString: "°C",
            latestValue: tempStats.latest,
            latestDate: wristTempPoints.last?.date,
            baselineMin: tempStats.mean.map { $0 - max(tempStats.stdDev, 0.35) },
            baselineMax: tempStats.mean.map { $0 + max(tempStats.stdDev, 0.35) },
            average14Days: meanLast(wristTempPoints, days: 14),
            history30Days: wristTempPoints,
            isPrivateLocalOnly: false
        )

        monitorMetrics = [respItem, rhrItem, hrvItem, spo2Item, tempItem]

        let stepsStats = computeStats(steps)
        let flightsStats = computeStats(flights)
        let energyStats = computeStats(energy)
        let vo2Stats = computeStats(vo2)
        let waterStats = computeStats(water)

        metrics = monitorMetrics + [
            HealthMetricItem(
                id: "vo2_max",
                title: "VO2 Max",
                subtitle: "Кардиовыносливость",
                icon: "figure.run",
                category: .activity,
                unitString: "мл/кг/мин",
                latestValue: vo2Stats.latest,
                latestDate: vo2.last?.date,
                baselineMin: vo2Stats.mean.map { $0 - 2.0 },
                baselineMax: vo2Stats.mean.map { $0 + 2.0 },
                average14Days: meanLast(vo2, days: 14),
                history30Days: vo2,
                isPrivateLocalOnly: false
            ),
            HealthMetricItem(
                id: "steps",
                title: "Шаги",
                subtitle: "Дневная активность",
                icon: "shoeprints.fill",
                category: .activity,
                unitString: "шагов",
                latestValue: stepsStats.latest,
                latestDate: steps.last?.date,
                baselineMin: 7000,
                baselineMax: 15000,
                average14Days: meanLast(steps, days: 14),
                history30Days: steps,
                isPrivateLocalOnly: false
            ),
            HealthMetricItem(
                id: "flights",
                title: "Подъём по лестнице",
                subtitle: "Этажей за день",
                icon: "figure.stairs",
                category: .activity,
                unitString: "эт.",
                latestValue: flightsStats.latest,
                latestDate: flights.last?.date,
                baselineMin: 5,
                baselineMax: 20,
                average14Days: meanLast(flights, days: 14),
                history30Days: flights,
                isPrivateLocalOnly: false
            ),
            HealthMetricItem(
                id: "active_energy",
                title: "Активные калории",
                subtitle: "Расход энергии",
                icon: "flame.fill",
                category: .activity,
                unitString: "ккал",
                latestValue: energyStats.latest,
                latestDate: energy.last?.date,
                baselineMin: energyStats.mean.map { $0 * 0.8 },
                baselineMax: energyStats.mean.map { $0 * 1.3 },
                average14Days: meanLast(energy, days: 14),
                history30Days: energy,
                isPrivateLocalOnly: false
            ),
            HealthMetricItem(
                id: "water",
                title: "Вода",
                subtitle: "Гидратация (Apple Health)",
                icon: "drop.circle.fill",
                category: .nutrition,
                unitString: "мл",
                latestValue: waterStats.latest,
                latestDate: water.last?.date,
                baselineMin: 1800,
                baselineMax: 3000,
                average14Days: meanLast(water, days: 14),
                history30Days: water,
                isPrivateLocalOnly: false
            ),
            HealthMetricItem(
                id: "body_mass",
                title: "Вес",
                subtitle: "Масса тела",
                icon: "scalemass.fill",
                category: .body,
                unitString: "кг",
                latestValue: wLatest.value,
                latestDate: wLatest.date,
                baselineMin: nil,
                baselineMax: nil,
                average14Days: wLatest.value,
                history30Days: [],
                isPrivateLocalOnly: false
            )
        ]

        let todaySteps = steps.last(where: { cal.isDateInToday($0.date) })?.value ?? 0
        let todayDaylight = daylight.last(where: { cal.isDateInToday($0.date) })?.value ?? 0
        let todayWorkouts = resolvedWorkouts.filter { cal.isDateInToday($0.date) }

        autoTags = [
            AutoHealthTag(
                id: "auto_steps",
                title: "10 000+ шагов",
                icon: "figure.walk",
                isActive: todaySteps >= 10_000,
                detail: todaySteps > 0 ? "\(Int(todaySteps)) шагов" : "Нет данных"
            ),
            AutoHealthTag(
                id: "auto_daylight",
                title: "20+ мин. дневного света",
                icon: "sun.max.fill",
                isActive: todayDaylight >= 20,
                detail: todayDaylight > 0 ? "\(Int(todayDaylight)) мин" : "Нет данных"
            ),
            AutoHealthTag(
                id: "auto_workout",
                title: "Тренировка выполнена",
                icon: "flame.fill",
                isActive: !todayWorkouts.isEmpty,
                detail: todayWorkouts.first?.activityName ?? "Нет"
            ),
            AutoHealthTag(
                id: "auto_sleep_goal",
                title: "Сон 7.5+ часов",
                icon: "bed.double.fill",
                isActive: lastNight.asleepHours >= 7.5,
                detail: lastNight.isEmpty ? "Нет данных" : String(format: "%.1f ч", lastNight.asleepHours)
            )
        ]

        events = [
            HealthEventItem(
                id: "workouts_14d",
                title: "Тренировки за 14 дней",
                count14Days: resolvedWorkouts.filter { $0.date >= now.addingTimeInterval(-14 * 86400) }.count,
                lastDate: resolvedWorkouts.first?.date
            )
        ]
    }

    func buildAIHealthContext(journalSummary: String = "", extraSummary: String = "") -> String {
        let formatter = Self.contextDateFormatter

        let workoutLines = workouts.prefix(6).map { w in
            "- \(w.activityName) (\(formatter.string(from: w.date))): \(Int(w.durationMinutes)) мин, \(Int(w.calories)) ккал, ср. пульс \(w.avgHeartRate.map { "\(Int($0))" } ?? "—")"
        }.joined(separator: "\n")

        let monitorLines = monitorMetrics.map { m in
            "- \(m.title): \(m.formattedLatest) (норма: \(m.formattedBaselineRange), статус: \(m.statusText))"
        }.joined(separator: "\n")

        let recStr = scores.recovery.map { "\($0)%" } ?? "нет данных"
        let strainStr = scores.strain.map { String(format: "%.1f/21.0", $0) } ?? "нет данных"
        let sleepStr = scores.sleepScore.map { "\($0)% (\(String(format: "%.1f", scores.sleepHours ?? 0)) ч)" } ?? "нет данных"

        return """
        Профиль: пол \(profile.biologicalSex), возраст \(profile.age.map { "\($0) лет" } ?? "—"), вес \(profile.weightKg.map { String(format: "%.1f кг", $0) } ?? "—"), рост \(profile.heightCm.map { String(format: "%.0f см", $0) } ?? "—").
        Главные оценки: Восстановление \(recStr), Нагрузка \(strainStr), Сон \(sleepStr).
        Кардионагрузка: \(scores.cardioLoad.statusTitle) (острая 7д: \(Int(scores.cardioLoad.acuteLoad7d)) ед/д, базовая 42д: \(Int(scores.cardioLoad.chronicLoad42d)) ед/д, отношение \(String(format: "%.2f", scores.cardioLoad.ratio))).
        Регулярность сна: \(scores.sleepRegularity.map { "разброс \($0.bedtimeSpreadMinutes) мин, долг сна \(String(format: "%.1f", $0.sleepDebtHours)) ч" } ?? "нет данных").
        Монитор биомаркеров:
        \(monitorLines)
        Последние тренировки:
        \(workoutLines.isEmpty ? "- Нет тренировок" : workoutLines)
        \(journalSummary.isEmpty ? "" : "\nДневник привычек (Журнал):\n\(journalSummary)")
        \(extraSummary.isEmpty ? "" : "\nСиловые, питание и цели:\n\(extraSummary)")
        """
    }

    private struct SeriesStats {
        let latest: Double?
        let mean: Double?
        let stdDev: Double
    }

    private func computeStats(_ points: [DailyDataPoint]) -> SeriesStats {
        guard !points.isEmpty else { return SeriesStats(latest: nil, mean: nil, stdDev: 0) }
        let values = points.map(\.value)
        let latest = values.last
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(max(1, values.count))
        return SeriesStats(latest: latest, mean: mean, stdDev: sqrt(variance))
    }

    private func meanLast(_ points: [DailyDataPoint], days: Int) -> Double? {
        let slice = points.suffix(days).map(\.value)
        guard !slice.isEmpty else { return nil }
        return slice.reduce(0, +) / Double(slice.count)
    }

    private func dateKey(for date: Date) -> String {
        Self.dayKeyFormatter.string(from: date)
    }

    private func loadProfile() {
        if let sex = try? healthStore.biologicalSex().biologicalSex {
            switch sex {
            case .female: profile.biologicalSex = "Женский"
            case .male: profile.biologicalSex = "Мужской"
            case .other: profile.biologicalSex = "Другой"
            case .notSet: profile.biologicalSex = "Не указан"
            @unknown default: profile.biologicalSex = "Не указан"
            }
        }
        if let dobComponents = try? healthStore.dateOfBirthComponents(),
           let birthDate = Calendar.current.date(from: dobComponents) {
            profile.age = Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year
        }
    }

    private func fetchDailyStatistics(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        options: HKStatisticsOptions,
        from startDate: Date,
        to endDate: Date
    ) async -> [DailyDataPoint] {
        guard let quantityType = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: .strictStartDate)
        let interval = DateComponents(day: 1)
        let anchor = Calendar.current.startOfDay(for: startDate)

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: quantityType,
                quantitySamplePredicate: predicate,
                options: options,
                anchorDate: anchor,
                intervalComponents: interval
            )
            query.initialResultsHandler = { _, results, _ in
                var points: [DailyDataPoint] = []
                results?.enumerateStatistics(from: startDate, to: endDate) { stats, _ in
                    let quantity = options == .cumulativeSum ? stats.sumQuantity() : stats.averageQuantity()
                    if let val = quantity?.doubleValue(for: unit), val > 0 {
                        points.append(DailyDataPoint(date: stats.startDate, value: val))
                    }
                }
                continuation.resume(returning: points)
            }
            healthStore.execute(query)
        }
    }

    private func fetchAverageQuantityInWindow(identifier: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date) async -> Double? {
        guard let qType = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: qType, quantitySamplePredicate: predicate, options: .discreteAverage) { _, stats, _ in
                continuation.resume(returning: stats?.averageQuantity()?.doubleValue(for: unit))
            }
            healthStore.execute(query)
        }
    }

    private func fetchLatestQuantity(identifier: HKQuantityTypeIdentifier, unit: HKUnit) async -> (value: Double?, date: Date?) {
        guard let quantityType = HKQuantityType.quantityType(forIdentifier: identifier) else { return (nil, nil) }
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(sampleType: quantityType, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, _ in
                let sample = samples?.first as? HKQuantitySample
                continuation.resume(returning: (sample?.quantity.doubleValue(for: unit), sample?.endDate))
            }
            healthStore.execute(query)
        }
    }

    private func fetchSleepSamples(from startDate: Date, to endDate: Date) async -> [RawSleepSample] {
        guard let sleepType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: [])

        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(sampleType: sleepType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, _ in
                let raws = ((samples as? [HKCategorySample]) ?? []).compactMap { SleepAnalyzer.raw(from: $0) }
                continuation.resume(returning: raws)
            }
            healthStore.execute(query)
        }
    }

    private func fetchHKWorkouts(from startDate: Date, to endDate: Date) async -> [HKWorkout] {
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate, limit: 120, sortDescriptors: [sort]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            healthStore.execute(query)
        }
    }

    private func fetchHeartRateSamples(from start: Date, to end: Date) async -> [HKQuantitySample] {
        guard let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(sampleType: hrType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            healthStore.execute(query)
        }
    }

    private func fetchRespiratorySamples(from start: Date, to end: Date) async -> [HKQuantitySample] {
        guard let rType = HKQuantityType.quantityType(forIdentifier: .respiratoryRate) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(sampleType: rType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            healthStore.execute(query)
        }
    }

    // MARK: - Дисковый кэш

    private func saveToDiskCache() {
        let payload = DiskCachePayload(
            savedAt: Date(),
            scores: scores,
            sleepNight: sleepNight,
            sleepNights: sleepNights,
            workouts: workouts,
            metrics: metrics,
            monitorMetrics: monitorMetrics,
            events: events,
            profile: profile
        )
        let url = cacheURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(payload) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func loadFromDiskCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let payload = try? JSONDecoder().decode(DiskCachePayload.self, from: data) else { return }
        self.scores = payload.scores
        self.sleepNight = payload.sleepNight
        self.sleepNights = payload.sleepNights
        self.workouts = payload.workouts
        self.metrics = payload.metrics
        self.monitorMetrics = payload.monitorMetrics
        self.events = payload.events
        self.profile = payload.profile
        self.lastSyncDate = payload.savedAt
    }

    private func saveWorkoutCache() {
        let snapshot = workoutCache
        let url = workoutCacheURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func loadWorkoutCache() {
        if let data = try? Data(contentsOf: workoutCacheURL),
           let decoded = try? JSONDecoder().decode([UUID: WorkoutSummaryItem].self, from: data) {
            self.workoutCache = decoded
        }
    }

    nonisolated private static func workoutName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "Бег"
        case .walking: return "Ходьба"
        case .cycling: return "Велосипед"
        case .swimming: return "Плавание"
        case .traditionalStrengthTraining: return "Силовая тренировка"
        case .functionalStrengthTraining: return "Функциональная тренировка"
        case .highIntensityIntervalTraining: return "HIIT"
        case .yoga: return "Йога"
        case .hiking: return "Хайкинг"
        default: return "Тренировка"
        }
    }
}
