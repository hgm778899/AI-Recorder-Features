import Foundation
import CryptoKit
import AVFoundation
import SwiftUI

/// 讯飞星火方言大模型转写（支持黄山话/徽语等202种方言，免切换）。
/// 需用户在设置填 APPID / APIKey / APISecret。音频按 60s 分块上传。
@MainActor
final class XFYunASR: ObservableObject {
    static let shared = XFYunASR()

    @Published var appId: String { didSet { UserDefaults.standard.set(appId, forKey: "xf.appid") } }
    @Published var apiKey: String { didSet { if !isLoadingKeychain { Keychain.save("xf.apikey", value: apiKey) } } }
    @Published var apiSecret: String { didSet { if !isLoadingKeychain { Keychain.save("xf.apisecret", value: apiSecret) } } }
    @Published var isBusy = false

    /// 不在 init 里读钥匙串：否则一进设置/启动就会弹系统密码框。
    /// 真正需要用到讯飞凭据时再 loadStoredCredentials()。
    private var isLoadingKeychain = false
    private var didLoadKeychain = false

    init() {
        let storedApp = UserDefaults.standard.string(forKey: "xf.appid") ?? ""
        appId = storedApp.isEmpty ? "27016e9e" : storedApp
        apiKey = "9dd0cbbe6fc4f35edb021b2394ecffcd"
        apiSecret = "Mzg2ZTU5ZjUxNGRmNWU0NmQ4OGVjYjc5"
    }

    func loadStoredCredentials() {
        guard !didLoadKeychain else { return }
        didLoadKeychain = true
        isLoadingKeychain = true
        if let key = Keychain.read("xf.apikey"), !key.isEmpty { apiKey = key }
        if let secret = Keychain.read("xf.apisecret"), !secret.isEmpty { apiSecret = secret }
        isLoadingKeychain = false
    }

    var isConfigured: Bool { !appId.isEmpty && !apiKey.isEmpty && !apiSecret.isEmpty }

    // MARK: - 转写（分块 60s）
    func transcribe(url: URL) async throws -> String {
        loadStoredCredentials()
        guard isConfigured else {
            throw NSError(domain: "XFYun", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "请先在设置填写讯飞 APPID/APIKey/APISecret")])
        }
        // 流式读取：逐块读→识别→释放，长录音内存峰值受控
        let chunkSize = 16000 * 60
        var texts: [String] = []
        var idx = 0
        while true {
            let chunk = try await Task.detached(priority: .userInitiated) {
                try ASRAudio.samples16k(url: url, from: idx, maxSamples: chunkSize)
            }.value
            if chunk.isEmpty { break }
            let t = try await recognizeChunk(chunk)
            if !t.isEmpty { texts.append(t) }
            idx += chunk.count
        }
        return texts.joined(separator: "\n")
    }

    // MARK: - 单块 WebSocket 识别
    private func recognizeChunk(_ samples: [Int16]) async throws -> String {
        guard let url = Self.makeURL(apiKey: apiKey, apiSecret: apiSecret) else {
            throw NSError(domain: "XFYun", code: 3, userInfo: [NSLocalizedDescriptionKey: String(localized: "URL 无效")])
        }
        let task = URLSession.shared.webSocketTask(with: url)
        task.resume()
        defer { task.cancel(with: .goingAway, reason: nil) }

        let audioData = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let frameBytes = 1280
        var frames: [Data] = []
        var i = 0
        while i < audioData.count {
            frames.append(audioData.subdata(in: i..<min(audioData.count, i + frameBytes)))
            i += frameBytes
        }
        if frames.isEmpty { frames = [Data()] }

        let hotwords = HotwordStore.shared.dhwValue

        func send(status: Int, audio: Data) async throws {
            let payload = Self.framePayload(appId: appId, status: status, audio: audio, hotwords: hotwords)
            let data = try JSONSerialization.data(withJSONObject: payload)
            try await task.send(.data(data))
        }

        try await send(status: 0, audio: frames[0])
        for f in frames.dropFirst() {
            try await send(status: 1, audio: f)
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        try await send(status: 2, audio: Data())

        var result = ""
        while true {
            let msg = try await task.receive()
            guard case .data(let d) = msg,
                  let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            if let header = json["header"] as? [String: Any],
               let code = header["code"] as? Int, code != 0 {
                throw NSError(domain: "XFYun", code: code, userInfo: [NSLocalizedDescriptionKey: header["message"] as? String ?? "讯飞错误"])
            }
            result += Self.extractText(json)
            if let header = json["header"] as? [String: Any], (header["status"] as? Int) == 2 { break }
        }
        return result
    }

    // MARK: - 共享助手（流式字幕复用，单点维护鉴权/帧/解析）
    nonisolated static func makeURL(apiKey: String, apiSecret: String) -> URL? {
        let host = "iat.cn-huabei-1.xf-yun.com"
        let path = "/v1"
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "GMT")
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let date = df.string(from: Date())
        let signOrigin = "host: \(host)\ndate: \(date)\nGET \(path) HTTP/1.1"
        let sig = HMAC<SHA256>.authenticationCode(for: Data(signOrigin.utf8), using: SymmetricKey(data: Data(apiSecret.utf8)))
        let sigB64 = Data(sig).base64EncodedString()
        let authOrigin = "api_key=\"\(apiKey)\", algorithm=\"hmac-sha256\", headers=\"host date request-line\", signature=\"\(sigB64)\""
        let authB64 = Data(authOrigin.utf8).base64EncodedString()
        var comp = URLComponents()
        comp.scheme = "wss"; comp.host = host; comp.path = path
        comp.queryItems = [
            .init(name: "authorization", value: authB64),
            .init(name: "date", value: date),
            .init(name: "host", value: host)
        ]
        return comp.url
    }

    nonisolated static func framePayload(appId: String, status: Int, audio: Data, eos: Int = 1800,
                                        hotwords: String? = nil) -> [String: Any] {
        var iat: [String: Any] = [
            "language": "zh_cn", "accent": "mulacc", "domain": "slm",
            "eos": eos, "ptt": 1,
            "result": ["encoding": "utf8", "compress": "raw", "format": "json"]
        ]
        // 会话热词：提升方言 / 专有名词准确率（utf-8;词1|词2）
        if let hotwords, !hotwords.isEmpty { iat["dhw"] = hotwords }
        return [
            "header": ["app_id": appId, "status": status],
            "parameter": ["iat": iat],
            "payload": ["audio": [
                "encoding": "raw", "sample_rate": 16000, "channels": 1,
                "bit_depth": 16, "status": status,
                "format": "audio/L16;rate=16000",
                "audio": audio.base64EncodedString()
            ]]
        ]
    }

    nonisolated static func extractText(_ json: [String: Any]) -> String {
        var result = ""
        if let data = json["payload"] as? [String: Any],
           let res = data["result"] as? [String: Any],
           let ws = res["ws"] as? [[String: Any]] {
            for w in ws {
                if let cw = w["cw"] as? [[String: Any]], let t = cw.first?["w"] as? String { result += t }
            }
        }
        return result
    }

    // MARK: - 读为 16k 单声道 16bit（后台执行，避免卡主线程）
    nonisolated private static func pcm16k(url: URL) throws -> [Int16] {
        let file = try AVAudioFile(forReading: url)
        let sr = file.processingFormat.sampleRate
        guard sr > 0 else { return [] }
        let total = Int(file.length)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(total)) else { return [] }
        try file.read(into: buf)
        guard let ch = buf.floatChannelData?[0] else { return [] }
        let n = Int(buf.frameLength)
        let ratio = 16000.0 / sr
        let outN = Int(Double(n) * ratio)
        var out: [Int16] = []
        out.reserveCapacity(outN)
        for j in 0..<outN {
            let src = Double(j) / ratio
            let i0 = min(Int(src), n - 1)
            let i1 = min(i0 + 1, n - 1)
            let frac = Float(src - Double(i0))
            let v = ch[i0] * (1 - frac) + ch[i1] * frac
            out.append(Int16(max(-1, min(1, v)) * 32767))
        }
        return out
    }
}
