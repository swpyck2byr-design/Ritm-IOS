import Foundation
import Combine
import Security
import UIKit
import AVFoundation

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct GeminiModelOption: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
}

enum GeminiCatalog {
    // Сверь актуальные ID моделей под своим ключом через /v1beta/models в Google AI Studio.
    static let defaultModel = "gemini-2.5-flash"

    static let presets: [GeminiModelOption] = [
        GeminiModelOption(id: "gemini-2.5-flash", title: "Gemini 2.5 Flash", subtitle: "Быстрый и универсальный по умолчанию"),
        GeminiModelOption(id: "gemini-2.5-flash-lite", title: "Gemini 2.5 Flash-Lite", subtitle: "Экономный и быстрый режим"),
        GeminiModelOption(id: "gemini-2.5-pro", title: "Gemini 2.5 Pro", subtitle: "Глубокий анализ и рассуждения")
    ]

    static func sanitizeModelID(_ raw: String) -> String {
        var model = raw.trimmed
        if model.hasPrefix("models/") {
            model = String(model.dropFirst("models/".count))
        }
        return model.isEmpty ? defaultModel : model
    }
}

enum KeychainStore {
    private static let service = "com.sport.app.gemini"
    private static let fallbackPrefix = "keychain.fallback."

    static func read(account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) {
            return value.trimmed
        }
        return (UserDefaults.standard.string(forKey: fallbackPrefix + account) ?? "").trimmed
    }

    static func write(_ value: String, account: String) {
        let clean = value.trimmed
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)

        guard !clean.isEmpty, let data = clean.data(using: .utf8) else {
            UserDefaults.standard.removeObject(forKey: fallbackPrefix + account)
            return
        }

        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)

        if status == errSecSuccess {
            UserDefaults.standard.removeObject(forKey: fallbackPrefix + account)
        } else {
            UserDefaults.standard.set(clean, forKey: fallbackPrefix + account)
        }
    }
}

enum GeminiError: LocalizedError {
    case missingKey
    case invalidModel
    case http(Int, String?)
    case blocked
    case empty
    case network(String)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Добавь API-ключ Gemini во вкладке «Настройки»."
        case .invalidModel:
            return "Некорректное название модели."
        case .http(let code, let message):
            let text = (message ?? "").trimmed
            if text.localizedCaseInsensitiveContains("location is not supported") {
                return "Gemini API недоступен в твоём регионе. Включи VPN."
            }
            switch code {
            case 400:
                if text.localizedCaseInsensitiveContains("api key") || text.localizedCaseInsensitiveContains("API_KEY_INVALID") {
                    return "Ключ не подошёл. Проверь его в Google AI Studio."
                }
                return "Запрос отклонён (400): \(text.isEmpty ? "неверный формат запроса" : text)"
            case 401, 403:
                return "Нет доступа (\(code)). Проверь ключ, биллинг и доступность Gemini в регионе."
            case 404:
                return "Модель не найдена (404). Проверь ID модели в настройках.\(text.isEmpty ? "" : " (\(text))")"
            case 429:
                return "Достигнут лимит запросов (429). Подожди немного."
            case 500...599:
                return "Сервер Gemini перегружен (\(code)). Попробуй ещё раз."
            default:
                return "Ошибка Gemini (\(code))\(text.isEmpty ? "" : ": \(text)")."
            }
        case .blocked:
            return "Gemini не стал отвечать на этот запрос."
        case .empty:
            return "Gemini вернул пустой ответ."
        case .network(let message):
            return "Нет соединения: \(message)"
        }
    }
}

struct AIConfig: Equatable {
    var apiKey: String
    var modelName: String
    var coachPersona: String

    static let defaultPersona = "Ты персональный спортивный AI-коуч и биоаналитик приложения Sport. Отвечай чётко, по делу и на русском языке, опираясь на данные здоровья, сна, восстановления, тренировок и дневника привычек."
}

struct ChatMessage: Identifiable, Equatable, Codable {
    enum Role: String, Codable {
        case user
        case model
    }

    var id = UUID()
    var role: Role
    var text: String
}

struct ParsedFoodItem: Codable {
    let dishName: String
    let calories: Double
    let proteinG: Double
    let fatG: Double
    let carbsG: Double
    let summaryText: String
}

@MainActor
final class AIService: ObservableObject {
    @Published var config: AIConfig {
        didSet { persistConfig(old: oldValue) }
    }
    @Published private(set) var messages: [ChatMessage]
    @Published private(set) var isGenerating: Bool = false
    @Published var errorMessage: String? = nil
    @Published var coachMemoryNotes: [String] = []
    @Published var isSpeaking: Bool = false

    private var currentTask: Task<Void, Never>?
    private let defaults = UserDefaults.standard
    private let memoryURL: URL
    private let synthesizer = AVSpeechSynthesizer()

    private enum Keys {
        static let model = "ai.model"
        static let persona = "ai.persona"
        static let history = "ai.history"
        static let apiKeyAccount = "gemini.apiKey"
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.memoryURL = docs.appendingPathComponent("sport_coach_memory_v1.json")

        let key = KeychainStore.read(account: Keys.apiKeyAccount)
        let savedModel = UserDefaults.standard.string(forKey: Keys.model) ?? GeminiCatalog.defaultModel
        let model = GeminiCatalog.sanitizeModelID(savedModel)
        let persona = UserDefaults.standard.string(forKey: Keys.persona) ?? AIConfig.defaultPersona
        self.config = AIConfig(apiKey: key, modelName: model, coachPersona: persona)

        if model != savedModel {
            UserDefaults.standard.set(model, forKey: Keys.model)
        }

        if let data = UserDefaults.standard.data(forKey: Keys.history),
           let saved = try? JSONDecoder().decode([ChatMessage].self, from: data) {
            self.messages = saved
        } else {
            self.messages = []
        }
        loadMemory()
    }

    var hasKey: Bool { !config.apiKey.trimmed.isEmpty }

    // MARK: - Память коуча и голос

    func addMemoryNote(_ note: String) {
        let clean = note.trimmed
        guard !clean.isEmpty, !coachMemoryNotes.contains(clean) else { return }
        coachMemoryNotes.insert(clean, at: 0)
        coachMemoryNotes = Array(coachMemoryNotes.prefix(20))
        saveMemory()
    }

    func removeMemoryNote(at index: Int) {
        guard coachMemoryNotes.indices.contains(index) else { return }
        coachMemoryNotes.remove(at: index)
        saveMemory()
    }

    func speakMorningBriefing(_ text: String) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
            isSpeaking = false
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.03
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stopSpeaking() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    private func saveMemory() {
        if let data = try? JSONEncoder().encode(coachMemoryNotes) {
            try? data.write(to: memoryURL)
        }
    }

    private func loadMemory() {
        if let data = try? Data(contentsOf: memoryURL),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            self.coachMemoryNotes = decoded
        } else {
            self.coachMemoryNotes = [
                "Цель: стабильное восстановление, прогресс в нагрузках и качественный сон."
            ]
        }
    }

    private func persistConfig(old: AIConfig) {
        if old.apiKey != config.apiKey {
            KeychainStore.write(config.apiKey.trimmed, account: Keys.apiKeyAccount)
        }
        if old.modelName != config.modelName {
            let cleanModel = GeminiCatalog.sanitizeModelID(config.modelName)
            defaults.set(cleanModel, forKey: Keys.model)
        }
        if old.coachPersona != config.coachPersona {
            defaults.set(config.coachPersona, forKey: Keys.persona)
        }
    }

    private func saveHistory() {
        let tail = Array(messages.suffix(60))
        if let data = try? JSONEncoder().encode(tail) {
            defaults.set(data, forKey: Keys.history)
        }
    }

    func clearHistory() {
        stop()
        messages.removeAll()
        errorMessage = nil
        saveHistory()
    }

    func stop() {
        currentTask?.cancel()
    }

    func resetPersona() {
        config.coachPersona = AIConfig.defaultPersona
    }

    // MARK: - 1. Стриминг диалога с памятью коуча

    func send(_ text: String, healthContext: String) {
        guard !isGenerating else { return }
        let trimmedText = text.trimmed
        guard !trimmedText.isEmpty else { return }

        errorMessage = nil
        guard hasKey else {
            errorMessage = GeminiError.missingKey.errorDescription
            return
        }

        if trimmedText.localizedCaseInsensitiveContains("цель") ||
            trimmedText.localizedCaseInsensitiveContains("хочу") ||
            trimmedText.localizedCaseInsensitiveContains("важно") {
            addMemoryNote(trimmedText)
        }

        messages.append(ChatMessage(role: .user, text: trimmedText))
        messages.append(ChatMessage(role: .model, text: ""))
        isGenerating = true

        let system = systemPrompt(healthContext: healthContext)
        let contents = buildContents()

        currentTask = Task { [weak self] in
            guard let self else { return }
            await self.run(system: system, contents: contents)
        }
    }

    // MARK: - 2. Утренний брифинг

    func generateOneShotRecommendation(healthContext: String) async -> String? {
        guard hasKey else { return nil }
        let system = "Ты спортивный AI-коуч. Дай 2 коротких конкретных предложения на русском языке по текущим показателям восстановления, сна и дневника. Без приветствий, без списков и без лишней воды."
        let contents: [[String: Any]] = [
            ["role": "user", "parts": [["text": healthContext]]]
        ]
        return try? await streamText(system: system, contents: contents).trimmed
    }

    // MARK: - 3. Еженедельный отчёт

    func generateWeeklyReport(healthContext: String) async -> String {
        guard hasKey else { return "Добавьте API-ключ Gemini в настройках для формирования еженедельного отчёта." }
        let system = """
        Ты спортивный аналитик. Составь структурированный еженедельный отчёт по данным пользователя:
        1. **Главные итоги недели** (сон, восстановление, нагрузка)
        2. **Что сработало хорошо**
        3. **Что скорректировать на следующей неделе**
        Пиши по-русски, конкретно, до 220 слов.
        """
        let contents: [[String: Any]] = [
            ["role": "user", "parts": [["text": healthContext]]]
        ]
        return (try? await streamText(system: system, contents: contents).trimmed) ?? "Не удалось сформировать отчёт."
    }

    // MARK: - 4. Цифровой двойник на день вперёд

    func simulateTomorrowFromPlan(planText: String, healthContext: String) async -> String {
        guard hasKey else { return "Добавьте API-ключ Gemini в настройках." }
        let system = """
        Ты симулятор «Цифровой двойник». Пользователь описывает свой план на сегодня (тренировка, еда, сон, кофеин).
        Спрогнозируй:
        - Ожидаемое качество сна и восстановление завтра утром
        - Главный риск для сна/восстановления
        - 1–2 конкретных изменения в плане сегодня, чтобы улучшить завтрашний результат.
        Пиши по-русски, кратко и по делу.
        """
        let prompt = "План на сегодня: \(planText)\n\nТекущие данные:\n\(healthContext)"
        let contents: [[String: Any]] = [
            ["role": "user", "parts": [["text": prompt]]]
        ]
        return (try? await streamText(system: system, contents: contents).trimmed) ?? "Не удалось построить прогноз."
    }

    // MARK: - 5. AI-Анализ фото еды со структурированным КБЖУ

    func analyzeFoodImageStructured(_ image: UIImage) async -> ParsedFoodItem? {
        guard hasKey else { return nil }
        guard let resized = image.resizedToMax(1024),
              let jpegData = resized.jpegData(compressionQuality: 0.78) else {
            return nil
        }
        let base64 = jpegData.base64EncodedString()
        let system = """
        Ты спортивный нутрициолог. Определи блюдо на фото и верни ТОЛЬКО валидный JSON без markdown-обёртки:
        {"dishName": "Название блюда", "calories": 520, "proteinG": 32, "fatG": 18, "carbsG": 55, "summaryText": "Короткий разбор влияния на восстановление и сон на русском"}
        """
        let contents: [[String: Any]] = [
            [
                "role": "user",
                "parts": [
                    ["text": "Оцени это блюдо по фото и верни JSON:"],
                    ["inlineData": ["mimeType": "image/jpeg", "data": base64]]
                ]
            ]
        ]
        guard let raw = try? await streamText(system: system, contents: contents) else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmed
        guard let data = cleaned.data(using: .utf8),
              let item = try? JSONDecoder().decode(ParsedFoodItem.self, from: data) else {
            return nil
        }
        return item
    }

    // MARK: - 6. AI-Парсинг текста в записи дневника

    func parseTextToJournal(_ text: String) async -> (toggles: [String: Bool], numbers: [String: Double], summary: String)? {
        guard hasKey else { return nil }
        let system = """
        Ты парсер спортивного дневника. Извлеки из текста пользователя факторы и верни ТОЛЬКО валидный JSON без markdown-обёртки.
        Доступные ключи toggles (true/false): "sugar", "supplements", "late_meal", "screen_bed", "cold_room", "stretching".
        Доступные ключи numbers (число): "caffeine" (порции), "alcohol" (порции), "stress" (1-5), "mood" (1-5).
        Формат ответа:
        {"toggles": {"late_meal": true}, "numbers": {"caffeine": 2}, "summary": "Короткое подтверждение на русском"}
        """
        let contents: [[String: Any]] = [
            ["role": "user", "parts": [["text": text]]]
        ]
        guard let raw = try? await streamText(system: system, contents: contents) else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmed

        guard let data = cleaned.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let toggles = json["toggles"] as? [String: Bool] ?? [:]
        var numbers: [String: Double] = [:]
        if let rawNums = json["numbers"] as? [String: Any] {
            for (k, v) in rawNums {
                if let d = v as? Double { numbers[k] = d }
                else if let i = v as? Int { numbers[k] = Double(i) }
            }
        }
        let summary = json["summary"] as? String ?? "Записи добавлены в журнал"
        return (toggles, numbers, summary)
    }

    // MARK: - 7. AI-Генератор плана тренировок на неделю

    func generateWeeklyWorkoutPlan(goal: String, daysPerWeek: Int, healthContext: String) async -> [AIWorkoutPlanDay] {
        guard hasKey else { return [] }
        let system = """
        Ты профессиональный тренер. Составь персональный план тренировок на \(daysPerWeek) дней под цель: "\(goal)", учитывая здоровье пользователя.
        Верни ТОЛЬКО JSON-массив объектов без markdown-тегов. Формат каждого элемента:
        {"dayName": "День 1 · Понедельник", "workoutTitle": "Название", "duration": "45 мин", "targetZone": "Зона 2 (130-145 уд/м)", "description": "Краткое описание"}
        """
        let contents: [[String: Any]] = [
            ["role": "user", "parts": [["text": healthContext]]]
        ]
        guard let raw = try? await streamText(system: system, contents: contents) else { return [] }
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmed

        guard let data = cleaned.data(using: .utf8),
              let plan = try? JSONDecoder().decode([AIWorkoutPlanDay].self, from: data) else {
            return []
        }
        return plan
    }

    func testConnection() async -> String? {
        guard hasKey else { return GeminiError.missingKey.errorDescription }
        let contents: [[String: Any]] = [
            ["role": "user", "parts": [["text": "Ответь одним словом: готов"]]]
        ]
        do {
            let reply = try await streamText(system: "Отвечай максимально коротко.", contents: contents)
            return reply.trimmed.isEmpty ? GeminiError.empty.errorDescription : nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Внутренняя сеть

    private func run(system: String, contents: [[String: Any]]) async {
        defer {
            isGenerating = false
            currentTask = nil
            if let last = messages.last, last.role == .model, last.text.isEmpty {
                messages.removeLast()
            }
            saveHistory()
        }

        do {
            _ = try await streamText(system: system, contents: contents) { chunk in
                self.appendToLast(chunk)
            }
            if let last = messages.last, last.role == .model, last.text.trimmed.isEmpty {
                errorMessage = GeminiError.empty.errorDescription
            }
        } catch is CancellationError {
        } catch let urlError as URLError where urlError.code == .cancelled {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func appendToLast(_ chunk: String) {
        guard let index = messages.indices.last, messages[index].role == .model else { return }
        messages[index].text += chunk
    }

    private func systemPrompt(healthContext: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "EEEE, d MMMM yyyy, HH:mm"
        let now = formatter.string(from: Date())

        let memoryBlock = coachMemoryNotes.isEmpty
            ? ""
            : "\nДолгосрочная память о пользователе и целях:\n" + coachMemoryNotes.map { "- \($0)" }.joined(separator: "\n")

        return """
        \(config.coachPersona)
        \(memoryBlock)

        Правила ответа: пиши по-русски, структурированно и конкретно (обычно до 150 слов). Используй **жирный** текст и списки «- ». Опирайся на реальные показатели ниже и помни цели из памяти. Ты не врач: при тревожных симптомах советуй обратиться к специалисту.

        Сейчас: \(now).

        Актуальные данные здоровья и дневника:
        \(healthContext)
        """
    }

    private func buildContents() -> [[String: Any]] {
        var result: [[String: Any]] = []
        for message in messages where !message.text.isEmpty {
            let role = message.role == .user ? "user" : "model"
            if let last = result.last,
               (last["role"] as? String) == role,
               let parts = last["parts"] as? [[String: String]],
               let previous = parts.first?["text"] {
                result[result.count - 1] = [
                    "role": role,
                    "parts": [["text": previous + "\n\n" + message.text]]
                ]
            } else {
                result.append(["role": role, "parts": [["text": message.text]]])
            }
        }
        while let first = result.first, (first["role"] as? String) == "model" {
            result.removeFirst()
        }
        return result
    }

    private func makeRequest(system: String, contents: [[String: Any]]) throws -> URLRequest {
        let key = config.apiKey.trimmed
        guard !key.isEmpty else { throw GeminiError.missingKey }

        let model = GeminiCatalog.sanitizeModelID(config.modelName)
        guard let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):streamGenerateContent?alt=sse")
        else {
            throw GeminiError.invalidModel
        }

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": contents
        ]

        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func streamText(
        system: String,
        contents: [[String: Any]],
        onChunk: (String) -> Void = { _ in }
    ) async throws -> String {
        let request = try makeRequest(system: system, contents: contents)
        var attempt = 0

        while true {
            var received = ""
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)

                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    var body = ""
                    for try await line in bytes.lines { body += line + "\n" }
                    throw GeminiError.http(http.statusCode, Self.extractErrorMessage(body))
                }

                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    guard line.hasPrefix("data:") else { continue }
                    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    guard !payload.isEmpty,
                          let data = payload.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                    else { continue }

                    if let feedback = object["promptFeedback"] as? [String: Any],
                       feedback["blockReason"] != nil {
                        throw GeminiError.blocked
                    }

                    guard let candidates = object["candidates"] as? [[String: Any]],
                          let first = candidates.first else { continue }

                    if let content = first["content"] as? [String: Any],
                       let parts = content["parts"] as? [[String: Any]] {
                        for part in parts {
                            if (part["thought"] as? Bool) == true { continue }
                            if let text = part["text"] as? String, !text.isEmpty {
                                received += text
                                onChunk(text)
                            }
                        }
                    }

                    if let reason = first["finishReason"] as? String,
                       (reason == "SAFETY" || reason == "PROHIBITED_CONTENT"),
                       received.isEmpty {
                        throw GeminiError.blocked
                    }
                }
                return received
            } catch GeminiError.http(let code, _) where code == 503 && attempt < 2 && received.isEmpty {
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(1_200_000_000) * UInt64(attempt))
                continue
            } catch let urlError as URLError where urlError.code != .cancelled {
                throw GeminiError.network(urlError.localizedDescription)
            }
        }
    }

    private static func extractErrorMessage(_ body: String) -> String? {
        let trimmedBody = body.trimmed
        guard !trimmedBody.isEmpty else { return nil }

        if let data = trimmedBody.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }
        return String(trimmedBody.prefix(240))
    }
}

extension UIImage {
    func resizedToMax(_ maxDimension: CGFloat) -> UIImage? {
        let ratio = min(maxDimension / size.width, maxDimension / size.height)
        if ratio >= 1 { return self }
        let newSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        UIGraphicsBeginImageContextWithOptions(newSize, false, 1.0)
        draw(in: CGRect(origin: .zero, size: newSize))
        let result = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        return result
    }
}
