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
        try await chat(system: system,
                       messages: [Message(role: .user, content: user)],
                       followOutputLanguage: followOutputLanguage)
    }

    /// 一条对话消息
    struct Message: Codable, Equatable {
        enum Role: String, Codable {
            case system, user, assistant
        }
        var role: Role
        var content: String
    }

    /// 多轮对话
    ///
    /// - Parameters:
    ///   - system: 系统提示
    ///   - messages: 历史消息（末条应是 user）
    ///   - followOutputLanguage: 是否追加输出语言指令
    static func chat(system: String,
                     messages: [Message],
                     followOutputLanguage: Bool = true) async throws -> String {
        let s = LLMSettings.shared
        guard s.isConfigured else { throw LLMError.notConfigured }
        let base = s.effectiveBaseURL
        guard !base.isEmpty else { throw LLMError.badURL }
        let sys = followOutputLanguage ? system + "\n\n" + AILanguage.outputDirective : system

        switch s.provider.style {
        case .openai:
            return try await openai(base: base, key: s.apiKey, model: s.model, system: sys, messages: messages)
        case .anthropic:
            return try await anthropic(base: base, key: s.apiKey, model: s.model, system: sys, messages: messages)
        case .gemini:
            return try await gemini(base: base, key: s.apiKey, model: s.model, system: sys, messages: messages)
        }
    }

    // MARK: OpenAI 兼容
    private static func openai(base: String, key: String, model: String, system: String, messages: [Message]) async throws -> String {
        guard let url = URL(string: base.hasSuffix("/") ? base + "chat/completions" : base + "/chat/completions") else { throw LLMError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var msgs: [[String: Any]] = [["role": "system", "content": system]]
        for m in messages {
            msgs.append(["role": m.role.rawValue, "content": m.content])
        }
        let body: [String: Any] = [
            "model": model,
            "messages": msgs,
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
    private static func anthropic(base: String, key: String, model: String, system: String, messages: [Message]) async throws -> String {
        guard let url = URL(string: base.hasSuffix("/") ? base + "messages" : base + "/messages") else { throw LLMError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let msgs: [[String: Any]] = messages.map { ["role": $0.role.rawValue, "content": $0.content] }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            "system": system,
            "messages": msgs
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await send(req)
        guard let content = json["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else { throw LLMError.badResponse }
        return text
    }

    // MARK: Gemini
    private static func gemini(base: String, key: String, model: String, system: String, messages: [Message]) async throws -> String {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let url = URL(string: "\(trimmed)/models/\(model):generateContent?key=\(key)") else { throw LLMError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Gemini 用 contents 数组；system 作为首条 user 内容
        var contents: [[String: Any]] = [["role": "user", "parts": [["text": system]]]]
        for m in messages {
            let role = m.role == .assistant ? "model" : "user"
            contents.append(["role": role, "parts": [["text": m.content]]])
        }
        let body: [String: Any] = [
            "contents": contents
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
