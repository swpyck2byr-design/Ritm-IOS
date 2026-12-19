import Foundation

enum JournalInputType: String, Codable {
    case toggle
    case stepper
    case scale
}

struct JournalFactorDefinition: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let icon: String
    let category: String
    let inputType: JournalInputType
    let unit: String
}

struct JournalDayEntry: Identifiable, Codable {
    var id: String { dateKey }
    let dateKey: String
    var toggleValues: [String: Bool] = [:]
    var numericValues: [String: Double] = [:]
    var note: String = ""

    var nextDayRecovery: Int? = nil
    var nextDaySleepScore: Int? = nil
    var nextDayDeepSleepHours: Double? = nil
    var nextDaySleepHours: Double? = nil
}

struct AutoHealthTag: Identifiable {
    let id: String
    let title: String
    let icon: String
    let isActive: Bool
    let detail: String
}

struct JournalImpactInsight: Identifiable {
    let id: String
    let factorTitle: String
    let icon: String
    let recoveryDelta: Int
    let deepSleepDeltaPercent: Int?
    let sampleCount: Int
}

struct ExperimentEvaluation {
    let statusTitle: String
    let detail: String
    let deltaPercent: Int
    let activeDaysCount: Int
    let controlDaysCount: Int
}

@MainActor
final class JournalStore: ObservableObject {
    @Published private(set) var entries: [String: JournalDayEntry] = [:]
    @Published var selectedDate: Date = Date()

    private let fileURL: URL

    static let factors: [JournalFactorDefinition] = [
        JournalFactorDefinition(id: "caffeine", title: "Кофеин после 15:00", icon: "cup.and.saucer.fill", category: "День", inputType: .stepper, unit: "порц."),
        JournalFactorDefinition(id: "alcohol", title: "Алкоголь", icon: "wineglass.fill", category: "День", inputType: .stepper, unit: "порц."),
        JournalFactorDefinition(id: "sugar", title: "Добавленный сахар", icon: "birthday.cake.fill", category: "День", inputType: .toggle, unit: ""),
        JournalFactorDefinition(id: "stress", title: "Уровень стресса", icon: "bolt.heart.fill", category: "День", inputType: .scale, unit: "/5"),
        JournalFactorDefinition(id: "mood", title: "Настроение", icon: "face.smiling.fill", category: "День", inputType: .scale, unit: "/5"),
        JournalFactorDefinition(id: "supplements", title: "Магний / Витамины", icon: "pills.fill", category: "День", inputType: .toggle, unit: ""),

        JournalFactorDefinition(id: "late_meal", title: "Поздний ужин (< 3ч до сна)", icon: "fork.knife", category: "Ночь", inputType: .toggle, unit: ""),
        JournalFactorDefinition(id: "screen_bed", title: "Телефон / экран в постели", icon: "iphone", category: "Ночь", inputType: .toggle, unit: ""),
        JournalFactorDefinition(id: "cold_room", title: "Прохладная спальня", icon: "snowflake", category: "Ночь", inputType: .toggle, unit: ""),
        JournalFactorDefinition(id: "stretching", title: "Растяжка / медитация", icon: "figure.mind.and.body", category: "Ночь", inputType: .toggle, unit: "")
    ]

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.fileURL = docs.appendingPathComponent("sport_journal_v1.json")
        load()
    }

    func dateKey(for date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    var currentEntry: JournalDayEntry {
        let key = dateKey(for: selectedDate)
        return entries[key] ?? JournalDayEntry(dateKey: key)
    }

    func factorsMapForContext() -> [String: (caffeineLate: Bool, lateMeal: Bool, alcohol: Bool, stressHigh: Bool)] {
        var map: [String: (caffeineLate: Bool, lateMeal: Bool, alcohol: Bool, stressHigh: Bool)] = [:]
        for (k, e) in entries {
            let caff = (e.numericValues["caffeine"] ?? 0) > 0
            let late = e.toggleValues["late_meal"] == true
            let alc = (e.numericValues["alcohol"] ?? 0) > 0
            let stress = (e.numericValues["stress"] ?? 0) >= 4
            map[k] = (caff, late, alc, stress)
        }
        return map
    }

    func setToggle(_ factorId: String, value: Bool) {
        let key = dateKey(for: selectedDate)
        var entry = entries[key] ?? JournalDayEntry(dateKey: key)
        entry.toggleValues[factorId] = value
        entries[key] = entry
        save()
    }

    func setNumeric(_ factorId: String, value: Double) {
        let key = dateKey(for: selectedDate)
        var entry = entries[key] ?? JournalDayEntry(dateKey: key)
        entry.numericValues[factorId] = value
        entries[key] = entry
        save()
    }

    func setNote(_ text: String) {
        let key = dateKey(for: selectedDate)
        var entry = entries[key] ?? JournalDayEntry(dateKey: key)
        entry.note = text
        entries[key] = entry
        save()
    }

    func copyFromYesterday() {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: selectedDate) else { return }
        let yKey = dateKey(for: yesterday)
        let tKey = dateKey(for: selectedDate)
        guard let yEntry = entries[yKey] else { return }

        var newEntry = entries[tKey] ?? JournalDayEntry(dateKey: tKey)
        newEntry.toggleValues = yEntry.toggleValues
        newEntry.numericValues = yEntry.numericValues
        entries[tKey] = newEntry
        save()
    }

    func syncMorningOutcome(recovery: Int?, sleepScore: Int?, sleepHours: Double?, deepSleepHours: Double?) {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return }
        let yKey = dateKey(for: yesterday)
        if var yEntry = entries[yKey] {
            if let recovery { yEntry.nextDayRecovery = recovery }
            if let sleepScore { yEntry.nextDaySleepScore = sleepScore }
            if let sleepHours { yEntry.nextDaySleepHours = sleepHours }
            if let deepSleepHours { yEntry.nextDayDeepSleepHours = deepSleepHours }
            entries[yKey] = yEntry
            save()
        }
    }

    func applyAIParsedFactors(toggles: [String: Bool], numbers: [String: Double], noteAppend: String?) {
        let key = dateKey(for: selectedDate)
        var entry = entries[key] ?? JournalDayEntry(dateKey: key)
        for (k, v) in toggles { entry.toggleValues[k] = v }
        for (k, v) in numbers { entry.numericValues[k] = v }
        if let n = noteAppend, !n.isEmpty {
            entry.note = entry.note.isEmpty ? n : "\(entry.note)\n\(n)"
        }
        entries[key] = entry
        save()
    }

    private func isFactorActive(_ factor: JournalFactorDefinition, in entry: JournalDayEntry) -> Bool {
        if factor.inputType == .toggle {
            return entry.toggleValues[factor.id] == true
        }
        let threshold: Double = factor.inputType == .scale ? 4.0 : 1.0
        return (entry.numericValues[factor.id] ?? 0) >= threshold
    }

    func calculateImpacts() -> [JournalImpactInsight] {
        let validEntries = entries.values.filter { $0.nextDayRecovery != nil }
        guard validEntries.count >= 2 else { return [] }

        var insights: [JournalImpactInsight] = []
        for factor in Self.factors {
            var withFactor: [Int] = []
            var withoutFactor: [Int] = []
            var deepWith: [Double] = []
            var deepWithout: [Double] = []

            for entry in validEntries {
                guard let rec = entry.nextDayRecovery else { continue }
                let active = isFactorActive(factor, in: entry)
                if active {
                    withFactor.append(rec)
                    if let d = entry.nextDayDeepSleepHours { deepWith.append(d) }
                } else {
                    withoutFactor.append(rec)
                    if let d = entry.nextDayDeepSleepHours { deepWithout.append(d) }
                }
            }

            if !withFactor.isEmpty && !withoutFactor.isEmpty {
                let avgWith = Double(withFactor.reduce(0, +)) / Double(withFactor.count)
                let avgWithout = Double(withoutFactor.reduce(0, +)) / Double(withoutFactor.count)
                let delta = Int((avgWith - avgWithout).rounded())

                var deepPct: Int? = nil
                if !deepWith.isEmpty && !deepWithout.isEmpty {
                    let avgDW = deepWith.reduce(0, +) / Double(deepWith.count)
                    let avgDWO = deepWithout.reduce(0, +) / Double(deepWithout.count)
                    if avgDWO > 0.05 {
                        deepPct = Int(((avgDW - avgDWO) / avgDWO * 100).rounded())
                    }
                }

                if abs(delta) >= 2 || (deepPct != nil && abs(deepPct!) >= 10) {
                    insights.append(JournalImpactInsight(
                        id: factor.id,
                        factorTitle: factor.title,
                        icon: factor.icon,
                        recoveryDelta: delta,
                        deepSleepDeltaPercent: deepPct,
                        sampleCount: withFactor.count
                    ))
                }
            }
        }
        return insights.sorted { abs($0.recoveryDelta) > abs($1.recoveryDelta) }
    }

    func evaluateExperiment(_ exp: PersonalExperiment) -> ExperimentEvaluation {
        let factor = Self.factors.first(where: { $0.id == exp.factorId }) ?? Self.factors[0]
        let expEntries = entries.values.filter { entry in
            guard let rec = entry.nextDayRecovery,
                  let d = DateFormatter.isoDay.date(from: entry.dateKey) else { return false }
            return d >= exp.startDate && rec > 0
        }

        var targetGroup: [Int] = []
        var controlGroup: [Int] = []

        for e in expEntries {
            guard let rec = e.nextDayRecovery else { continue }
            let active = isFactorActive(factor, in: e)
            let matchesGoal = exp.targetBehavior ? active : !active
            if matchesGoal {
                targetGroup.append(rec)
            } else {
                controlGroup.append(rec)
            }
        }

        guard targetGroup.count >= 2 && controlGroup.count >= 2 else {
            return ExperimentEvaluation(
                statusTitle: "Сбор данных",
                detail: "Нужно минимум по 2 дня с соблюдением условия и без него. Продолжайте отмечать журнал.",
                deltaPercent: 0,
                activeDaysCount: targetGroup.count,
                controlDaysCount: controlGroup.count
            )
        }

        let avgTarget = Double(targetGroup.reduce(0, +)) / Double(targetGroup.count)
        let avgControl = Double(controlGroup.reduce(0, +)) / Double(controlGroup.count)
        let delta = Int((avgTarget - avgControl).rounded())

        let status: String
        let detail: String
        if abs(delta) >= 5 {
            status = delta > 0 ? "Эффект подтверждается" : "Негативный эффект"
            detail = "В дни по условию эксперимента восстановление в среднем \(Int(avgTarget))% против \(Int(avgControl))% без условия (\(delta >= 0 ? "+" : "")\(delta) п.п.)."
        } else {
            status = "Слабый эффект / совпадение"
            detail = "Разница между \(Int(avgTarget))% и \(Int(avgControl))% невелика — возможно, на сон сильнее влияют другие факторы."
        }

        return ExperimentEvaluation(
            statusTitle: status,
            detail: detail,
            deltaPercent: delta,
            activeDaysCount: targetGroup.count,
            controlDaysCount: controlGroup.count
        )
    }

    func buildAIJournalSummary() -> String {
        let recentKeys = entries.keys.sorted().suffix(7)
        if recentKeys.isEmpty { return "Записей в дневнике пока нет." }

        var lines: [String] = []
        for key in recentKeys {
            guard let e = entries[key] else { continue }
            var tags: [String] = []
            for f in Self.factors {
                if f.inputType == .toggle, e.toggleValues[f.id] == true {
                    tags.append(f.title)
                } else if let val = e.numericValues[f.id], val > 0 {
                    tags.append("\(f.title): \(Int(val))\(f.unit)")
                }
            }
            let recStr = e.nextDayRecovery.map { " -> Восстановление утром: \($0)%" } ?? ""
            let deepStr = e.nextDayDeepSleepHours.map { String(format: ", глубокий сон: %.1f ч", $0) } ?? ""
            let noteStr = e.note.isEmpty ? "" : " (Заметка: \(e.note))"
            if !tags.isEmpty || !e.note.isEmpty {
                lines.append("• \(key): \(tags.joined(separator: ", "))\(noteStr)\(recStr)\(deepStr)")
            }
        }
        return lines.isEmpty ? "Записей за 7 дней нет." : lines.joined(separator: "\n")
    }

    private func writeLocalFile() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL)
        }
    }

    private func save() {
        writeLocalFile()
    }

    private func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: JournalDayEntry].self, from: data) {
            self.entries = decoded
        }
    }
}

private extension DateFormatter {
    static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
