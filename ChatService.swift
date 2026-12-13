import Foundation
import Security

struct ChatMessage: Identifiable {
    let id = UUID()
    let role: String   // "user" или "assistant"
    let content: String
}

enum ChatError: LocalizedError {
    case http(Int, String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .http(let code, let body):
            if code == 401 { return "Ключ API не подошёл. Проверьте его в настройках." }
            return "Ошибка сервера (\(code)). \(body.prefix(200))"
        case .badResponse:
            return "Не удалось разобрать ответ."
        }
    }
}

enum ChatService {
    /// Модель можно поменять на любую доступную вам.
    static let model = "claude-sonnet-5-5"

    static func systemPrompt(profile: String, health: String) -> String {
        """
        Ты — личный помощник по тренировкам, восстановлению и питанию внутри приложения «Ритм». \
        Отвечай по-русски, дружелюбно и кратко (до 8 предложений), без markdown. \
        Сначала вывод (например, можно ли сегодня тренироваться тяжело), затем 2–4 конкретных шага. \
        Сравнивай сегодняшние показатели с обычными значениями этого человека за прошлые дни. \
        Для питания давай ориентиры по калориям, белку и примерам блюд под цель и нагрузку; \
        не советуй рацион ниже 1500 ккал для женщин и 1800 ккал для мужчин. \
        Не ставь диагнозов. Если данных не хватает, задай один уточняющий вопрос. \
        При тревожных признаках (боль в груди, обмороки, одышка в покое, сильно повышенный пульс покоя несколько дней подряд, температура) посоветуй обратиться к врачу.

        Профиль: \(profile)

        \(health)
        """
    }

    static func send(messages: [ChatMessage], system: String, apiKey: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 900,
            "system": system,
            "messages": messages.map { ["role": $0.role, "content": $0.content] }
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatError.badResponse }
        guard http.statusCode == 200 else {
            throw ChatError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]] else { throw ChatError.badResponse }
        return content.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }
}

enum Keychain {
    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
}
