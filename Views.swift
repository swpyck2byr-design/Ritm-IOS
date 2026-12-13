import SwiftUI

private let keyName = "anthropic.key"

// MARK: - Сегодня

struct TodayView: View {
    @EnvironmentObject var health: HealthStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let r = health.readiness {
                        ring(r)
                    } else {
                        if health.loading { ProgressView().padding() }
                        Text(health.status)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding()
                    }
                    if !health.days.isEmpty { history }
                    Button {
                        UIPasteboard.general.string = health.summary()
                    } label: {
                        Label("Скопировать сводку для Claude", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(health.days.isEmpty)
                }
                .padding()
            }
            .navigationTitle("Сегодня")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await health.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .task { await health.refresh() }
            .refreshable { await health.refresh() }
        }
    }

    private func color(_ s: Int) -> Color {
        s >= 75 ? .green : s >= 55 ? .mint : s >= 35 ? .orange : .red
    }

    private func ring(_ r: Readiness) -> some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 16)
                Circle().trim(from: 0, to: CGFloat(r.score) / 100)
                    .stroke(color(r.score), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack {
                    Text("\(r.score)").font(.system(size: 60, weight: .heavy, design: .rounded))
                    Text("готовность").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(width: 210, height: 210)
            Text(r.title).font(.title3.bold())
            Text(r.hint).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if r.hrvBase == nil && r.rhrBase == nil {
                Text("Ваша норма HRV и пульса ещё считается: нужно хотя бы 3 дня с данными.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Последние дни").font(.headline)
            ForEach(health.days.suffix(7).reversed()) { d in
                HStack {
                    Text(d.date, format: .dateTime.day().month(.abbreviated)).frame(width: 64, alignment: .leading)
                    Spacer()
                    Text(d.sleepHours.map { String(format: "сон %.1f ч", $0) } ?? "сон —")
                    Text(d.hrv.map { String(format: "HRV %.0f", $0) } ?? "HRV —")
                    Text(d.restingHR.map { String(format: "ЧСС %.0f", $0) } ?? "ЧСС —")
                }
                .font(.footnote)
                Divider()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Помощник

struct CoachView: View {
    @EnvironmentObject var health: HealthStore
    @State private var messages: [ChatMessage] = []
    @State private var input = ""
    @State private var busy = false
    @State private var error: String?

    private let quick = ["Готов ли я сегодня к тренировке?", "Что мне съесть сегодня?", "Как улучшить восстановление?", "План тренировок на неделю"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if Keychain.get(keyName).isEmpty {
                    Text("Чтобы помощник отвечал здесь, добавьте ключ API в настройках. Без ключа можно скопировать сводку на вкладке «Сегодня» и вставить её в чат Claude.")
                        .font(.footnote).padding(12)
                        .background(Color.orange.opacity(0.15))
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if messages.isEmpty {
                                Text("Привет! Я вижу ваши данные из «Здоровья» и помогу решить, как тренироваться и что есть.")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(messages) { m in
                                Text(m.content)
                                    .padding(12)
                                    .background(m.role == "user" ? Color.accentColor : Color.secondary.opacity(0.15))
                                    .foregroundStyle(m.role == "user" ? Color.white : Color.primary)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                                    .frame(maxWidth: .infinity, alignment: m.role == "user" ? .trailing : .leading)
                                    .id(m.id)
                            }
                            if busy { ProgressView() }
                            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                        }
                        .padding()
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(quick, id: \.self) { q in
                            Button(q) { send(q) }.buttonStyle(.bordered).font(.footnote)
                        }
                    }
                    .padding(.horizontal)
                }
                HStack {
                    TextField("Спросите что угодно", text: $input, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                    Button { send(input) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.largeTitle)
                    }
                    .disabled(busy || input.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding()
            }
            .navigationTitle("Помощник")
        }
    }

    private func profileText() -> String {
        let d = UserDefaults.standard
        func v(_ k: String) -> String { d.string(forKey: k) ?? "" }
        return "пол \(v("sex")), возраст \(v("age")), рост \(v("height")) см, вес \(v("weight")) кг, цель: \(v("goal")). Дополнительно: \(v("about"))"
    }

    private func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        let key = Keychain.get(keyName)
        guard !key.isEmpty else {
            error = "Добавьте ключ API в настройках."
            return
        }
        messages.append(ChatMessage(role: "user", content: t))
        input = ""
        busy = true
        error = nil
        var history = Array(messages.suffix(12))
        while let first = history.first, first.role != "user" { history.removeFirst() }
        let system = ChatService.systemPrompt(profile: profileText(), health: health.summary())
        Task {
            do {
                let reply = try await ChatService.send(messages: history, system: system, apiKey: key)
                messages.append(ChatMessage(role: "assistant", content: reply))
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

// MARK: - Настройки

struct SettingsView: View {
    @AppStorage("sex") private var sex = "мужской"
    @AppStorage("age") private var age = ""
    @AppStorage("height") private var height = ""
    @AppStorage("weight") private var weight = ""
    @AppStorage("goal") private var goal = "держать форму"
    @AppStorage("about") private var about = ""
    @State private var apiKey = Keychain.get(keyName)

    var body: some View {
        NavigationStack {
            Form {
                Section("Профиль") {
                    Picker("Пол", selection: $sex) {
                        Text("мужской").tag("мужской")
                        Text("женский").tag("женский")
                    }
                    TextField("Возраст", text: $age).keyboardType(.numberPad)
                    TextField("Рост, см", text: $height).keyboardType(.numberPad)
                    TextField("Вес, кг", text: $weight).keyboardType(.decimalPad)
                    Picker("Цель", selection: $goal) {
                        ForEach(["похудеть", "держать форму", "набрать мышцы", "улучшить выносливость"], id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Как тренируюсь, травмы, питание", text: $about, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    SecureField("Ключ API Anthropic", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: apiKey) { _, new in Keychain.set(new.trimmingCharacters(in: .whitespacesAndNewlines), for: keyName) }
                    Link("Получить ключ на console.anthropic.com", destination: URL(string: "https://console.anthropic.com")!)
                } header: {
                    Text("Помощник в приложении")
                } footer: {
                    Text("Ключ хранится в Keychain на этом телефоне. Запросы оплачиваются отдельно от подписки Claude, обычно это копейки за сообщение. Без ключа приложение всё равно показывает ваши данные и умеет копировать сводку.")
                }
            }
            .navigationTitle("Настройки")
        }
    }
}

// MARK: - Все данные

struct AllDataView: View {
    @EnvironmentObject var health: HealthStore

    private func uniqueGroups(_ names: [String]) -> [String] {
        var out: [String] = []
        for n in names where !out.contains(n) { out.append(n) }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                if health.loading {
                    HStack { ProgressView(); Text("Загружаю…") }
                } else if !health.status.isEmpty {
                    Text(health.status).foregroundStyle(.secondary)
                }

                let p = health.profile
                if p.age != nil || p.sex != nil || p.weightKg != nil || p.heightCm != nil {
                    Section("Профиль из «Здоровья»") {
                        if let a = p.age { LabeledContent("Возраст", value: "\(a)") }
                        if let s = p.sex { LabeledContent("Пол", value: s) }
                        if let w = p.weightKg { LabeledContent("Вес", value: String(format: "%.1f кг", w)) }
                        if let h = p.heightCm { LabeledContent("Рост", value: String(format: "%.0f см", h)) }
                    }
                }

                if !health.workouts.isEmpty {
                    Section("Тренировки за 14 дней") {
                        ForEach(health.workouts) { w in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(w.name)
                                    Text(w.date, format: .dateTime.day().month(.abbreviated))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Int(w.minutes.rounded())) мин" + (w.kcal.map { ", \(Int($0.rounded())) ккал" } ?? ""))
                                    .font(.footnote)
                            }
                        }
                    }
                }

                ForEach(uniqueGroups(health.metrics.map { $0.group }), id: \.self) { g in
                    Section(g) {
                        ForEach(health.metrics.filter { $0.group == g }) { m in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(m.name)
                                    Spacer()
                                    Text("\(fmt(m.latest)) \(m.unit)").bold()
                                }
                                Text("в среднем \(fmt(m.average)) за \(m.days) дн.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                ForEach(uniqueGroups(health.events.map { $0.group }), id: \.self) { g in
                    Section("\(g) за 14 дней (только на этом телефоне)") {
                        ForEach(health.events.filter { $0.group == g }) { e in
                            LabeledContent(e.name, value: "\(e.count)")
                        }
                    }
                }
            }
            .navigationTitle("Все данные")
            .refreshable { await health.refresh() }
            .task { if health.days.isEmpty { await health.refresh() } }
        }
    }
}
