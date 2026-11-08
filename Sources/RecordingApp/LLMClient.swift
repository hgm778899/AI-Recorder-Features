import Foundation

/// 云端大模型客户端，支持 OpenAI 兼容 / Anthropic / Gemini 三种协议。
@MainActor
enum LLMClient {

    enum LLMError: LocalizedError {
        case notConfigured, badURL, http(Int, String), badResponse
        var errorDescription: String? {
            switch self {
            case .notConfigured: return String(localized: "未配置大模型 API Key")
            case .badURL: return String(localized: "无效的 API 地址")
            case .http(let code, let msg): return "HTTP \(code): \(msg)"
            case .badResponse: return String(localized: "无法解析模型返回")
            }
        }
    }

    static func chat(system: String, user: String, followOutputLanguage: Bool = true) async throws -> String {
        let s = LLMSettings.shared
        guard s.isConfigured else { throw LLMError.notConfigured }
        let base = s.effectiveBaseURL
        guard !base.isEmpty else { throw LLMError.badURL }
        let system = followOutputLanguage ? system + "\n\n" + AILanguage.outputDirective : system

        switch s.provider.style {
        case .openai: return try await openai(base: base, key: s.apiKey, model: s.model, system: system, user: user)
        case .anthropic: return try await anthropic(base: base, key: s.apiKey, model: s.model, system: system, user: user)
        case .gemini: return try await gemini(base: base, key: s.apiKey, model: s.model, system: system, user: user)
        }
    }

    // MARK: OpenAI 兼容
    private static func openai(base: String, key: String, model: String, system: String, user: String) async throws -> String {
        guard let url = URL(string: base.hasSuffix("/") ? base + "chat/completions" : base + "/chat/completions") else { throw LLMError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ],
            "temperature": 0.7
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await send(req)
        guard let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else { throw LLMError.badResponse }
        return content
    }

    // MARK: Anthropic
    private static func anthropic(base: String, key: String, model: String, system: String, user: String) async throws -> String {
        guard let url = URL(string: base.hasSuffix("/") ? base + "messages" : base + "/messages") else { throw LLMError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            "system": system,
            "messages": [["role": "user", "content": user]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await send(req)
        guard let content = json["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else { throw LLMError.badResponse }
        return text
    }

    // MARK: Gemini
    private static func gemini(base: String, key: String, model: String, system: String, user: String) async throws -> String {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let url = URL(string: "\(trimmed)/models/\(model):generateContent?key=\(key)") else { throw LLMError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "contents": [["parts": [["text": system + "\n\n" + user]]]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await send(req)
        guard let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else { throw LLMError.badResponse }
        return text
    }

    private static func send(_ req: URLRequest) async throws -> [String: Any] {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200...299).contains(code) else {
            let msg = (json["error"] as? [String: Any])?["message"] as? String
                ?? String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw LLMError.http(code, msg)
        }
        return json
    }
}
