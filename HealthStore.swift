import Foundation
import HealthKit

struct DayData: Identifiable {
    let date: Date
    var sleepHours: Double?
    var hrv: Double?
    var restingHR: Double?
    var steps: Double?
    var id: Date { date }
}

struct Metric: Identifiable {
    let id: String
    let name: String
    let group: String
    let unit: String
    let latest: Double
    let latestDate: Date
    let average: Double
    let days: Int
}

struct EventCount: Identifiable {
    let id: String
    let name: String
    let group: String
    let count: Int
}

struct WorkoutInfo: Identifiable {
    let id = UUID()
    let date: Date
    let name: String
    let minutes: Double
    let kcal: Double?
}

struct HealthProfile {
    var age: Int?
    var sex: String?
    var weightKg: Double?
    var heightCm: Double?
}

struct Readiness {
    let score: Int
    let title: String
    let hint: String
    let hrvBase: Double?
    let rhrBase: Double?
}

private func clamp(_ x: Double) -> Double { min(100, max(0, x)) }
private let coreIDs: Set<String> = ["HeartRateVariabilitySDNN", "RestingHeartRate", "StepCount"]

@MainActor
final class HealthStore: ObservableObject {
    @Published var days: [DayData] = []
    @Published var metrics: [Metric] = []
    @Published var events: [EventCount] = []
    @Published var workouts: [WorkoutInfo] = []
    @Published var profile = HealthProfile()
    @Published var status = "Нажмите обновление, чтобы загрузить данные из «Здоровья»."
    @Published var loading = false

    private let store = HKHealthStore()
    private let cal = Calendar.current
    private let windowDays = 14

    // MARK: Загрузка всего

    func refresh() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            status = "«Здоровье» недоступно на этом устройстве."
            return
        }
        loading = true
        defer { loading = false }

        // 1. Собираем все типы данных, которые есть в этой версии iOS.
        let qItems = parseCatalog(quantityCatalog)
        let cItems = parseCatalog(categoryCatalog)
        var qTypes: [String: HKQuantityType] = [:]
        for i in qItems {
            if let t = HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier(rawValue: "HKQuantityTypeIdentifier" + i.id)) { qTypes[i.id] = t }
        }
        var cTypes: [String: HKCategoryType] = [:]
        for i in cItems {
            if let t = HKObjectType.categoryType(forIdentifier: HKCategoryTypeIdentifier(rawValue: "HKCategoryTypeIdentifier" + i.id)) { cTypes[i.id] = t }
        }

        var read = Set<HKObjectType>()
        qTypes.values.forEach { read.insert($0) }
        cTypes.values.forEach { read.insert($0) }
        if let s = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { read.insert(s) }
        if let s = HKObjectType.categoryType(forIdentifier: .appleStandHour) { read.insert(s) }
        read.insert(HKObjectType.workoutType())
        read.insert(HKObjectType.activitySummaryType())
        read.insert(HKObjectType.electrocardiogramType())
        read.insert(HKObjectType.audiogramSampleType())
        read.insert(HKSeriesType.workoutRoute())
        read.insert(HKSeriesType.heartbeat())
        let characteristics: [HKCharacteristicTypeIdentifier] = [.dateOfBirth, .biologicalSex, .bloodType, .fitzpatrickSkinType, .wheelchairUse, .activityMoveMode]
        for c in characteristics {
            if let t = HKObjectType.characteristicType(forIdentifier: c) { read.insert(t) }
        }
        if #available(iOS 18.0, *) { read.insert(HKObjectType.stateOfMindType()) }

        // 2. Один системный запрос разрешений на всё сразу.
        do {
            try await store.requestAuthorization(toShare: [], read: read)
        } catch {
            status = "Не удалось запросить доступ: \(error.localizedDescription)"
            return
        }
        status = "Загружаю данные…"

        // 3. Единицы измерения.
        let preferred = (try? await store.preferredUnits(for: Set(qTypes.values))) ?? [:]
        let fixed: [String: HKUnit] = [
            "HeartRateVariabilitySDNN": HKUnit.secondUnit(with: .milli),
            "RestingHeartRate": HKUnit.count().unitDivided(by: .minute()),
            "StepCount": HKUnit.count(),
            "BodyMass": HKUnit.gramUnit(with: .kilo),
            "Height": HKUnit.meterUnit(with: .centi)
        ]
        var units: [String: HKUnit] = [:]
        for (id, t) in qTypes {
            if let u = fixed[id] ?? preferred[t] { units[id] = u }
        }

        // 4. Все числовые показатели за последние дни, параллельно.
        let start = cal.date(byAdding: .day, value: -windowDays, to: cal.startOfDay(for: Date()))!
        var series: [String: [Date: Double]] = [:]
        await withTaskGroup(of: (String, [Date: Double]).self) { group in
            for (id, t) in qTypes {
                guard let u = units[id] else { continue }
                group.addTask { (id, await self.daily(t, unit: u, from: start)) }
            }
            for await (id, s) in group where !s.isEmpty { series[id] = s }
        }

        var ms: [Metric] = []
        for item in qItems {
            guard let s = series[item.id], let u = units[item.id], let last = s.keys.max() else { continue }
            let vals = Array(s.values)
            ms.append(Metric(id: item.id, name: item.name, group: item.group, unit: unitText(u),
                             latest: s[last] ?? 0, latestDate: last,
                             average: vals.reduce(0, +) / Double(vals.count), days: vals.count))
        }
        metrics = ms

        // 5. Сон и основные дни.
        let sleep = await sleepByDay(from: start)
        var result: [DayData] = []
        for offset in 0...windowDays {
            let d = cal.date(byAdding: .day, value: offset, to: start)!
            result.append(DayData(date: d, sleepHours: sleep[d],
                                  hrv: series["HeartRateVariabilitySDNN"]?[d],
                                  restingHR: series["RestingHeartRate"]?[d],
                                  steps: series["StepCount"]?[d]))
        }
        days = result

        // 6. События и симптомы (хранятся только на телефоне).
        var ev: [EventCount] = []
        await withTaskGroup(of: (CatalogItem, Int).self) { group in
            for item in cItems {
                guard let t = cTypes[item.id] else { continue }
                group.addTask { (item, await self.count(t, from: start)) }
            }
            for await (item, n) in group where n > 0 {
                ev.append(EventCount(id: item.id, name: item.name, group: item.group, count: n))
            }
        }
        events = ev.sorted { $0.name < $1.name }

        // 7. Тренировки и профиль.
        workouts = await loadWorkouts(from: start)
        await loadProfile()

        let hasData = !ms.isEmpty || sleep.count > 0 || !ev.isEmpty || !workouts.isEmpty
        status = hasData ? "" : "Данных пока нет. Проверьте разрешения: Настройки → Здоровье → Доступ к данным и устройства → Ритм."
    }

    // MARK: Запросы

    private func daily(_ type: HKQuantityType, unit: HKUnit, from start: Date) async -> [Date: Double] {
        let cumulative = type.aggregationStyle == .cumulative
        let opts: HKStatisticsOptions = cumulative ? .cumulativeSum : .discreteAverage
        let isPercent = unit == HKUnit.percent()
        return await withCheckedContinuation { cont in
            let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: nil, options: opts,
                                                    anchorDate: start, intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, collection, _ in
                var out: [Date: Double] = [:]
                collection?.enumerateStatistics(from: start, to: Date()) { stat, _ in
                    let quantity = cumulative ? stat.sumQuantity() : stat.averageQuantity()
                    if let quantity {
                        var v = quantity.doubleValue(for: unit)
                        if isPercent { v *= 100 }
                        out[stat.startDate] = v
                    }
                }
                cont.resume(returning: out)
            }
            store.execute(query)
        }
    }

    private func count(_ type: HKCategoryType, from start: Date) async -> Int {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date())
        return await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, res, _ in
                cont.resume(returning: res?.count ?? 0)
            }
            store.execute(query)
        }
    }

    /// Сон считается по дню пробуждения; пересекающиеся записи (часы + телефон) объединяются.
    private func sleepByDay(from start: Date) async -> [Date: Double] {
        let type = HKCategoryType(.sleepAnalysis)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date())
        let samples: [HKCategorySample] = await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, res, _ in
                cont.resume(returning: (res as? [HKCategorySample]) ?? [])
            }
            store.execute(query)
        }
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map { $0.rawValue })
        var byDay: [Date: [(Date, Date)]] = [:]
        for s in samples where asleep.contains(s.value) {
            let day = cal.startOfDay(for: s.endDate.addingTimeInterval(6 * 3600))
            byDay[day, default: []].append((s.startDate, s.endDate))
        }
        var out: [Date: Double] = [:]
        for (day, intervals) in byDay {
            var total = 0.0
            var current: (Date, Date)?
            for iv in intervals.sorted(by: { $0.0 < $1.0 }) {
                if let c = current {
                    if iv.0 <= c.1 { current = (c.0, max(c.1, iv.1)) }
                    else { total += c.1.timeIntervalSince(c.0); current = iv }
                } else { current = iv }
            }
            if let c = current { total += c.1.timeIntervalSince(c.0) }
            out[day] = total / 3600
        }
        return out
    }

    private func loadWorkouts(from start: Date) async -> [WorkoutInfo] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date())
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let list: [HKWorkout] = await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate, limit: 40, sortDescriptors: [sort]) { _, res, _ in
                cont.resume(returning: (res as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }
        return list.map { w in
            let kcal = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            return WorkoutInfo(date: w.endDate, name: workoutName(w.workoutActivityType), minutes: w.duration / 60, kcal: kcal)
        }
    }

    private func workoutName(_ t: HKWorkoutActivityType) -> String {
        switch t {
        case .running: return "Бег"
        case .walking: return "Ходьба"
        case .hiking: return "Поход"
        case .cycling: return "Велосипед"
        case .swimming: return "Плавание"
        case .traditionalStrengthTraining: return "Силовая"
        case .functionalStrengthTraining: return "Функциональная силовая"
        case .highIntensityIntervalTraining: return "HIIT"
        case .yoga: return "Йога"
        case .pilates: return "Пилатес"
        case .elliptical: return "Эллипс"
        case .rowing: return "Гребля"
        case .coreTraining: return "Кор"
        default: return "Тренировка"
        }
    }

    private func latestValue(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        let type = HKQuantityType(id)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, res, _ in
                cont.resume(returning: (res?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit))
            }
            store.execute(query)
        }
    }

    private func loadProfile() async {
        var p = HealthProfile()
        if let comps = try? store.dateOfBirthComponents(), let dob = cal.date(from: comps) {
            p.age = cal.dateComponents([.year], from: dob, to: Date()).year
        }
        if let sex = try? store.biologicalSex().biologicalSex {
            p.sex = sex == .male ? "мужской" : (sex == .female ? "женский" : nil)
        }
        p.weightKg = await latestValue(.bodyMass, unit: HKUnit.gramUnit(with: .kilo))
        p.heightCm = await latestValue(.height, unit: HKUnit.meterUnit(with: .centi))
        profile = p

        // Подставляем в профиль помощника то, что ещё не заполнено.
        let d = UserDefaults.standard
        func fill(_ key: String, _ value: String?) {
            if let value, (d.string(forKey: key) ?? "").isEmpty { d.set(value, forKey: key) }
        }
        fill("age", p.age.map { String($0) })
        fill("sex", p.sex)
        fill("weight", p.weightKg.map { String(format: "%.1f", $0) })
        fill("height", p.heightCm.map { String(Int($0.rounded())) })
    }

    private func unitText(_ u: HKUnit) -> String {
        let map = ["count/min": "уд/мин", "count": "", "degC": "°C", "kcal": "ккал", "ms": "мс", "min": "мин",
                   "hr": "ч", "m": "м", "km": "км", "s": "с", "mmHg": "мм рт. ст.", "kg": "кг", "cm": "см",
                   "mg/dL": "мг/дл", "count/s": "/с"]
        return map[u.unitString] ?? u.unitString
    }

    // MARK: Готовность

    var readiness: Readiness? {
        guard let idx = days.lastIndex(where: { $0.sleepHours != nil || $0.hrv != nil || $0.restingHR != nil }) else { return nil }
        let today = days[idx]
        let past = days[..<idx].suffix(14)
        let hrvs = past.compactMap(\.hrv)
        let rhrs = past.compactMap(\.restingHR)
        var parts: [(score: Double, weight: Double)] = []
        var hrvBase: Double?
        var rhrBase: Double?

        if let h = today.sleepHours { parts.append((clamp((h - 4) / 4 * 100), 0.4)) }
        if hrvs.count >= 3, let h = today.hrv {
            let b = hrvs.reduce(0, +) / Double(hrvs.count)
            hrvBase = b
            parts.append((clamp(75 + (h / b - 1) * 200), 0.35))
        }
        if rhrs.count >= 3, let r = today.restingHR {
            let b = rhrs.reduce(0, +) / Double(rhrs.count)
            rhrBase = b
            parts.append((clamp(75 - (r - b) * 6), 0.25))
        }
        guard !parts.isEmpty else { return nil }
        let w = parts.reduce(0) { $0 + $1.weight }
        let score = Int((parts.reduce(0) { $0 + $1.score * $1.weight } / w).rounded())

        let (title, hint): (String, String)
        switch score {
        case 75...: (title, hint) = ("Готовы к тяжёлой тренировке", "Можно делать интенсив или поднимать рабочие веса.")
        case 55..<75: (title, hint) = ("Тренируйтесь в обычном режиме", "Умеренная нагрузка, без рекордов.")
        case 35..<55: (title, hint) = ("Только лёгкая активность", "Прогулка, мобильность, техника с малым весом.")
        default: (title, hint) = ("Нужен отдых", "Сон, еда и спокойный день сегодня полезнее тренировки.")
        }
        return Readiness(score: score, title: title, hint: hint, hrvBase: hrvBase, rhrBase: rhrBase)
    }

    // MARK: Сводка для помощника

    /// В сводку попадают числовые показатели, тренировки и базовый профиль.
    /// Симптомы, данные о цикле и события остаются только на телефоне.
    func summary() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM"
        func n(_ v: Double?, _ digits: Int = 1) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "нет данных" }

        var out: [String] = []
        var bits: [String] = []
        if let a = profile.age { bits.append("возраст \(a)") }
        if let s = profile.sex { bits.append("пол \(s)") }
        if let w = profile.weightKg { bits.append(String(format: "вес %.1f кг", w)) }
        if let h = profile.heightCm { bits.append(String(format: "рост %.0f см", h)) }
        if !bits.isEmpty { out.append("Из «Здоровья»: " + bits.joined(separator: ", ") + ".") }

        out.append("По дням (старые сверху, HRV в SDNN):")
        out += days.suffix(14).map { d in
            "\(f.string(from: d.date)): сон \(n(d.sleepHours)) ч, HRV \(n(d.hrv, 0)) мс, пульс покоя \(n(d.restingHR, 0)), шагов \(n(d.steps, 0))"
        }
        if let r = readiness { out.append("Оценка готовности приложения: \(r.score) из 100 (\(r.title)).") }

        if !workouts.isEmpty {
            out.append("Тренировки за \(windowDays) дней:")
            out += workouts.prefix(15).map { w in
                "\(f.string(from: w.date)): \(w.name), \(Int(w.minutes.rounded())) мин" + (w.kcal.map { ", \(Int($0.rounded())) ккал" } ?? "")
            }
        }
        let other = metrics.filter { !coreIDs.contains($0.id) }.prefix(70)
        if !other.isEmpty {
            out.append("Другие показатели (последнее значение; среднее за дни с данными):")
            out += other.map { m in
                "\(m.name): \(fmt(m.latest)) \(m.unit) (\(f.string(from: m.latestDate))); среднее \(fmt(m.average)) за \(m.days) дн."
            }
        }
        return out.joined(separator: "\n")
    }
}

func fmt(_ v: Double) -> String {
    abs(v) >= 100 ? String(format: "%.0f", v) : String(format: "%.1f", v)
}
