import Foundation
import SwiftUI

/// 自建 ASR 服务器客户端：把录音 POST 到你自己的 FunASR / SenseVoice / Whisper 服务。
/// 接口约定：POST multipart/form-data，字段 `file`（16k WAV），可选 `language`；
/// 返回 JSON（取 text/result/transcript 字段）或纯文本。兼容常见自建服务（如 SenseVoice gradio 的 /api/transcribe）。
@MainActor
final class CustomASR: ObservableObject {
    static let shared = CustomASR()

    @Published var endpoint: String { didSet { UserDefaults.standard.set(endpoint, forKey: "asr.custom.endpoint") } }
    @Published var apiKey: String { didSet { Keychain.save("asr.custom.key", value: apiKey) } }
    @Published var model: String { didSet { UserDefaults.standard.set(model, forKey: "asr.custom.model") } }
    @Published var isBusy = false

    init() {
        endpoint = UserDefaults.standard.string(forKey: "asr.custom.endpoint") ?? ""
        apiKey = Keychain.read("asr.custom.key") ?? ""
        model = UserDefaults.standard.string(forKey: "asr.custom.model") ?? "auto"
    }

    /// 模型选择（服务端按此字段加载对应模型）
    static let modelOptions: [(id: String, name: String)] = [
        ("auto", "自动（服务端默认）"),
        ("sensevoice", "SenseVoice-Small"),
        ("funasr-nano", "Fun-ASR-Nano（7方言）"),
        ("dolphin", "Dolphin（22方言）")
    ]

    var isConfigured: Bool { !endpoint.trimmingCharacters(in: .whitespaces).isEmpty }

    enum CustomError: LocalizedError {
        case notConfigured, badURL, http(Int), badResponse
        var errorDescription: String? {
            switch self {
            case .notConfigured: return String(localized: "请先在设置填写自建 ASR 服务器地址")
            case .badURL: return String(localized: "无效的服务器地址")
            case .http(let c): return String(localized: "服务器返回错误（HTTP \(c)）")
            case .badResponse: return String(localized: "无法解析服务器返回")
            }
        }
    }

    /// 整段转写（长录音按 60s 分块上传拼接）。
    func transcribe(url: URL) async throws -> String {
        guard isConfigured else { throw CustomError.notConfigured }
        let samples = try await Task.detached(priority: .userInitiated) { try ASRAudio.samples16k(url: url) }.value
        guard !samples.isEmpty else { return "" }
        let chunk = 16000 * 60
        var texts: [String] = []
        var i = 0
        while true {
            let samples = try await Task.detached(priority: .userInitiated) {
                try ASRAudio.samples16k(url: url, from: i, maxSamples: chunk)
            }.value
            if samples.isEmpty { break }
            let wav = ASRAudio.wav(samples: samples)
            let t = try await recognize(wav: wav)
            if !t.isEmpty { texts.append(t) }
            i += samples.count
        }
        return texts.joined(separator: "\n")
    }

    /// 上传一段 WAV，返回识别文本。
    func recognize(wav: Data) async throws -> String {
        guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespaces)) else { throw CustomError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        let boundary = "----ASRBoundary\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }

        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        field("language", "auto")
        field("model", model)
        // 专业词库（JSON 数组），自建服务若支持热词即可提升准确率
        let hotwords = HotwordStore.shared.allTerms
        if !hotwords.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: hotwords),
           let json = String(data: data, encoding: .utf8) {
            field("hotwords", json)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wav)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CustomError.badResponse }
        guard (200...299).contains(http.statusCode) else { throw CustomError.http(http.statusCode) }
        return Self.parseText(data)
    }

    /// 兼容多种返回格式：JSON 的 text/result/transcript/data，或纯文本。
    nonisolated static func parseText(_ data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) {
            if let dict = json as? [String: Any] {
                for key in ["text", "result", "transcript", "transcription", "data"] {
                    if let s = dict[key] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                if let arr = dict["result"] as? [[String: Any]], let s = arr.first?["text"] as? String {
                    return s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            if let s = json as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}