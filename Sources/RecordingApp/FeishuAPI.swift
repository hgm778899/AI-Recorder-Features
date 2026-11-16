import Foundation
import SwiftUI

/// 飞书开放平台客户端（自建应用 / tenant_access_token）。
///
/// 支持三件事：
/// 1. 把转写稿写成飞书新版文档（docx）
/// 2. 读取妙记基础信息、下载妙记音视频
/// 3. 导出妙记文字记录
///
/// 凭据只存在本机：App Secret 放 Keychain，App ID 放 UserDefaults。
@MainActor
final class FeishuAPI: ObservableObject {
    static let shared = FeishuAPI()

    @Published var appID: String { didSet { UserDefaults.standard.set(appID, forKey: "feishu.appID") } }
    @Published var appSecret: String { didSet { Keychain.save("feishu.appSecret", value: appSecret) } }
    /// 设置页展示的连接状态
    @Published var statusText: String = ""
    @Published var isTesting = false

    private var cachedToken: String?
    private var tokenExpiry: Date = .distantPast
    private var tokenAppID: String = ""

    private let base = "https://open.feishu.cn"

    init() {
        appID = UserDefaults.standard.string(forKey: "feishu.appID") ?? ""
        appSecret = Keychain.read("feishu.appSecret") ?? ""
    }

    var isConfigured: Bool { !appID.isEmpty && !appSecret.isEmpty }

    // MARK: - 错误

    struct APIError: LocalizedError {
        let code: Int
        let message: String
        var errorDescription: String? {
            code == 0 ? message : String(localized: "飞书接口错误 \(code)：\(message)")
        }
    }

    // MARK: - 鉴权

    private static let tokenInvalidCodes: Set<Int> = [99991661, 99991663, 99991664, 99991668]

    func tenantToken(force: Bool = false) async throws -> String {
        guard isConfigured else {
            throw APIError(code: -1, message: String(localized: "请先在设置里填写飞书 App ID 和 App Secret"))
        }
        if !force,
           let token = cachedToken,
           tokenAppID == appID,
           Date() < tokenExpiry {
            return token
        }

        var req = URLRequest(url: URL(string: base + "/open-apis/auth/v3/tenant_access_token/internal")!)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "app_id": appID,
            "app_secret": appSecret
        ])
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = json["code"] as? Int ?? -1
        guard code == 0, let token = json["tenant_access_token"] as? String else {
            let msg = json["msg"] as? String ?? String(localized: "获取 tenant_access_token 失败")
            throw APIError(code: code, message: msg)
        }
        cachedToken = token
        tokenAppID = appID
        let expire = json["expire"] as? Double ?? Double(json["expire"] as? Int ?? 7200)
        tokenExpiry = Date().addingTimeInterval(max(60, expire - 120))
        return token
    }

    /// 连接测试：能拿到 token 就说明 App ID / Secret 正确
    func testConnection() async {
        guard !isTesting else { return }
        isTesting = true
        statusText = String(localized: "正在连接…")
        defer { isTesting = false }
        do {
            _ = try await tenantToken(force: true)
            statusText = String(localized: "连接成功")
        } catch {
            statusText = error.localizedDescription
        }
    }

    func resetToken() {
        cachedToken = nil
        tokenExpiry = .distantPast
    }

    // MARK: - 底层请求

    private func send(path: String,
                      method: String = "GET",
                      body: [String: Any]? = nil,
                      retryOnTokenError: Bool = true) async throws -> Data {
        let token = try await tenantToken()
        guard let url = URL(string: base + path) else {
            throw APIError(code: -2, message: String(localized: "接口地址无效"))
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 401 || status == 403 {
            // 可能是 token 过期
            if retryOnTokenError {
                resetToken()
                _ = try? await tenantToken(force: true)
                return try await send(path: path, method: method, body: body, retryOnTokenError: false)
            }
        }

        // 飞书业务错误通常是 HTTP 200 + {code,msg}
        if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let code = json["code"] as? Int, code != 0 {
            if retryOnTokenError, Self.tokenInvalidCodes.contains(code) {
                resetToken()
                _ = try? await tenantToken(force: true)
                return try await send(path: path, method: method, body: body, retryOnTokenError: false)
            }
            let msg = json["msg"] as? String ?? "HTTP \(status)"
            throw APIError(code: code, message: msg)
        }
        guard (200...299).contains(status) else {
            let text = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw APIError(code: status, message: text)
        }
        return data
    }

    private func sendJSON(path: String,
                          method: String = "GET",
                          body: [String: Any]? = nil) async throws -> [String: Any] {
        let data = try await send(path: path, method: method, body: body)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    // MARK: - 云文档（docx）

    /// 创建一篇新文档，返回 (document_id, 访问链接)
    func createDocument(title: String) async throws -> (id: String, url: URL?) {
        let json = try await sendJSON(path: "/open-apis/docx/v1/documents",
                                      method: "POST",
                                      body: ["title": String(title.prefix(240))])
        guard let data = json["data"] as? [String: Any],
              let doc = data["document"] as? [String: Any],
              let id = doc["document_id"] as? String else {
            throw APIError(code: -3, message: String(localized: "创建飞书文档失败"))
        }
        let url = try? await documentURL(id: id)
        return (id, url)
    }

    /// 往文档根节点追加一批 block（单次上限 50）
    func append(blocks: [[String: Any]], to documentID: String) async throws {
        var start = 0
        while start < blocks.count {
            let end = min(start + 50, blocks.count)
            let chunk = Array(blocks[start..<end])
            _ = try await sendJSON(
                path: "/open-apis/docx/v1/documents/\(documentID)/blocks/\(documentID)/children",
                method: "POST",
                body: ["children": chunk]
            )
            start = end
            if start < blocks.count {
                // 单篇文档并发编辑上限 3 次/秒
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
    }

    /// 查文档访问链接（需要 drive:drive.metadata:readonly）
    func documentURL(id: String) async throws -> URL? {
        let json = try await sendJSON(path: "/open-apis/drive/v1/metas/batch_query",
                                      method: "POST",
                                      body: [
                                        "request_docs": [["doc_token": id, "doc_type": "docx"]],
                                        "with_url": true
                                      ])
        guard let data = json["data"] as? [String: Any],
              let metas = data["metas"] as? [[String: Any]],
              let first = metas.first,
              let raw = first["url"] as? String else { return nil }
        return URL(string: raw)
    }

    // MARK: - 妙记（Minutes）

    struct MinuteInfo {
        let token: String
        let title: String
        let duration: TimeInterval
        let pageURL: URL?
    }

    /// 从链接或裸 token 里取 minute_token（链接末段）
    static func minuteToken(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 链接（可带尾巴 / 查询串）或裸 token 都取最后一段
        if let url = URL(string: trimmed) {
            let parts = url.path.split(separator: "/")
            if let last = parts.last, !last.isEmpty {
                return String(last)
            }
        }
        let allowed = CharacterSet.alphanumerics
        if !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return trimmed
        }
        return nil
    }

    func minuteInfo(token: String) async throws -> MinuteInfo {
        let json = try await sendJSON(path: "/open-apis/minutes/v1/minutes/\(token)")
        guard let data = json["data"] as? [String: Any],
              let minute = data["minute"] as? [String: Any] else {
            throw APIError(code: -4, message: String(localized: "妙记信息为空"))
        }
        let title = minute["title"] as? String ?? "妙记"
        let durationMS = Double(minute["duration"] as? String ?? "0") ?? 0
        let pageURL = (minute["url"] as? String).flatMap(URL.init(string:))
        return MinuteInfo(token: token, title: title, duration: durationMS / 1000, pageURL: pageURL)
    }

    /// 下载妙记音视频到本地（返回落盘 URL）
    func downloadMinuteMedia(_ info: MinuteInfo, to directory: URL) async throws -> URL {
        let json = try await sendJSON(path: "/open-apis/minutes/v1/minutes/\(info.token)/media")
        guard let data = json["data"] as? [String: Any],
              let raw = data["download_url"] as? String,
              let url = URL(string: raw) else {
            throw APIError(code: -5, message: String(localized: "没有拿到妙记音视频下载链接"))
        }

        let (tmp, resp) = try await URLSession.shared.download(from: url)
        let mime = (resp as? HTTPURLResponse)?.mimeType ?? resp.mimeType ?? ""
        let ext: String
        if mime.contains("mp4") || mime.contains("video") { ext = "mp4" }
        else if mime.contains("mpeg") { ext = "mp3" }
        else if mime.contains("wav") { ext = "wav" }
        else { ext = "m4a" }

        let safe = info.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = safe.isEmpty ? "妙记-\(info.token)" : safe
        let dest = directory.appendingPathComponent("\(name).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// 导出妙记文字记录（带说话人和时间戳，txt）
    func minuteTranscript(token: String) async throws -> String {
        let data = try await send(
            path: "/open-apis/minutes/v1/minutes/\(token)/transcript?need_speaker=true&need_timestamp=true&file_format=txt"
        )
        if let text = String(data: data, encoding: .utf8), !text.isEmpty {
            return text
        }
        if let text = String(data: data, encoding: .utf16), !text.isEmpty {
            return text
        }
        throw APIError(code: -6, message: String(localized: "文字记录为空或编码无法识别"))
    }

    // MARK: - 拼文档内容

    /// 把一条录音写成飞书文档，返回文档链接
    @discardableResult
    func createMeetingDoc(title: String,
                          createdAt: Date,
                          duration: TimeInterval,
                          segments: [TranscriptSegment],
                          summary: MeetingSummary?,
                          markers: [RecordingMarker] = []) async throws -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let docTitle = "\(title) · \(formatter.string(from: createdAt))"

        let created = try await createDocument(title: docTitle)
        var blocks: [[String: Any]] = []

        blocks.append(Self.text("录音时间：\(formatter.string(from: createdAt))　时长：\(Self.hms(duration))"))
        blocks.append(Self.divider())

        if let summary, !summary.isEmpty {
            blocks.append(Self.heading("摘要", level: 2))
            if !summary.headline.isEmpty {
                blocks.append(Self.text(summary.headline))
            }
            if !summary.keyPoints.isEmpty {
                blocks.append(Self.heading("要点", level: 3))
                for p in summary.keyPoints { blocks.append(Self.bullet(p)) }
            }
            if !summary.decisions.isEmpty {
                blocks.append(Self.heading("决议", level: 3))
                for d in summary.decisions { blocks.append(Self.bullet(d)) }
            }
            if !summary.actionItems.isEmpty {
                blocks.append(Self.heading("待办", level: 3))
                for item in summary.actionItems {
                    blocks.append(Self.todo("[\(Self.hms(item.time))] \(item.text)"))
                }
            }
            blocks.append(Self.divider())
        }

        if !markers.isEmpty {
            blocks.append(Self.heading("标记", level: 2))
            for m in markers {
                let name = m.name.isEmpty ? String(localized: "标记") : m.name
                blocks.append(Self.bullet("[\(Self.hms(m.time))] \(name)"))
            }
            blocks.append(Self.divider())
        }

        blocks.append(Self.heading("转写全文", level: 2))
        if segments.isEmpty {
            blocks.append(Self.text(String(localized: "（还没有转写内容）")))
        } else {
            // 单篇文档块数有上限，超长转写只写前 1200 段
            for seg in segments.prefix(1200) {
                let who = (seg.speaker?.isEmpty == false) ? "\(seg.speaker!)：" : ""
                blocks.append(Self.text("[\(Self.hms(seg.time))] \(who)\(seg.text)"))
            }
            if segments.count > 1200 {
                blocks.append(Self.text(String(localized: "（其余 \(segments.count - 1200) 段已省略）")))
            }
        }

        try await append(blocks: blocks, to: created.id)
        // 应用身份创建的文档默认只有应用能看，尽力开成「组织内可阅读」
        _ = try? await sendJSON(
            path: "/open-apis/drive/v1/permissions/\(created.id)/public?type=docx",
            method: "PATCH",
            body: ["link_share_entity": "tenant_readable"]
        )
        return created.url
    }

    // MARK: - docx block 构造

    private static func runs(_ text: String) -> [[String: Any]] {
        [["text_run": ["content": text]]]
    }

    static func text(_ text: String) -> [String: Any] {
        ["block_type": 2, "text": ["elements": runs(text), "style": [:]]]
    }

    static func heading(_ text: String, level: Int = 2) -> [String: Any] {
        let type = min(9, max(1, level)) + 2        // heading1 = 3
        let key = "heading\(min(9, max(1, level)))"
        return ["block_type": type, key: ["elements": runs(text), "style": [:]]]
    }

    static func bullet(_ text: String) -> [String: Any] {
        ["block_type": 12, "bullet": ["elements": runs(text), "style": [:]]]
    }

    static func todo(_ text: String, done: Bool = false) -> [String: Any] {
        ["block_type": 17, "todo": ["elements": runs(text), "style": ["done": done]]]
    }

    static func divider() -> [String: Any] {
        ["block_type": 22, "divider": [:]]
    }

    static func hms(_ t: Double) -> String {
        let total = max(0, Int(t.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - 妙记导入

/// 把一篇飞书妙记导入成一条录音：下载音视频 + 写入文字记录。
@MainActor
final class MinuteImporter: ObservableObject {
    static let shared = MinuteImporter()

    @Published var isImporting = false
    @Published var progressText = ""

    /// 解析妙记文字记录，尽量还原成带时间的段落
    static func parseSegments(from text: String, duration: TimeInterval) -> [TranscriptSegment] {
        let lines = text.components(separatedBy: .newlines)

        // 1) 找出带时间戳的行，按时间戳切段
        var timed: [(time: Double, body: String)] = []
        var currentTime: Double?
        var buffer: [String] = []

        func flush() {
            guard let t = currentTime else { return }
            let body = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { timed.append((t, body)) }
            buffer.removeAll()
        }

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if let (t, rest) = parseTimeLine(line) {
                flush()
                currentTime = t
                if !rest.isEmpty { buffer.append(rest) }
            } else if currentTime != nil {
                buffer.append(line)
            }
        }
        flush()

        if timed.count >= 3 {
            return timed.map { item in
                let (speaker, body) = splitSpeaker(item.body)
                return TranscriptSegment(time: item.time, text: body, speaker: speaker)
            }
        }

        // 2) 没有时间戳：按空行分段，再按字数估时间
        let paragraphs = text
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if paragraphs.count >= 2 {
            let totalChars = max(1, paragraphs.reduce(0) { $0 + $1.count })
            var t: Double = 0
            return paragraphs.map { p in
                let (speaker, body) = splitSpeaker(p)
                let seg = TranscriptSegment(time: t, text: body, speaker: speaker)
                t += duration > 0
                    ? duration * Double(p.count) / Double(totalChars)
                    : Double(p.count) * 0.18
                return seg
            }
        }

        // 3) 兜底：整段一条
        let (speaker, body) = splitSpeaker(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return body.isEmpty ? [] : [TranscriptSegment(time: 0, text: body, speaker: speaker)]
    }

    /// 解析 `[00:12] xxx` / `00:12:03 xxx` / `00:12 - xxx`
    private static func parseTimeLine(_ line: String) -> (Double, String)? {
        let pattern = #"^\s*[\[\(]?(\d{1,2}):(\d{2})(?::(\d{2}))?[\]\)]?\s*[-–—:]?\s*(.*)$"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let m = re.firstMatch(in: line, range: range), m.numberOfRanges >= 5 else { return nil }
        func group(_ i: Int) -> String? {
            guard i < m.numberOfRanges, let r = Range(m.range(at: i), in: line) else { return nil }
            return String(line[r])
        }
        let a = Double(group(1) ?? "") ?? 0
        let b = Double(group(2) ?? "") ?? 0
        let c = group(3).flatMap(Double.init)
        let time = c.map { a * 3600 + b * 60 + $0 } ?? (a * 60 + b)
        let rest = (group(4) ?? "").trimmingCharacters(in: .whitespaces)
        // 纯数字行（如 "12:34"）也算时间戳，但不要误伤正文里的冒号
        return (time, rest)
    }

    /// 拆出「说话人 1：」/「Speaker 2:」前缀
    private static func splitSpeaker(_ text: String) -> (String?, String) {
        let pattern = #"^(说话人\s*\d+|Speaker\s*\d+|speaker\s*\d+)\s*[:：]\s*(.+)$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return (nil, text)
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let m = re.firstMatch(in: text, range: range), m.numberOfRanges == 3,
              let sr = Range(m.range(at: 1), in: text),
              let br = Range(m.range(at: 2), in: text) else {
            return (nil, text)
        }
        return (String(text[sr]), String(text[br]))
    }

    /// 导入一篇妙记：下载音视频 → 入库 → 写入文字记录
    func importMinute(linkOrToken: String, store: RecordingStore) async throws -> RecordingStore.Recording {
        guard !isImporting else {
            throw FeishuAPI.APIError(code: -7, message: String(localized: "正在导入中，请稍候"))
        }
        isImporting = true
        progressText = String(localized: "正在读取妙记信息…")
        defer {
            isImporting = false
            progressText = ""
        }

        guard let token = FeishuAPI.minuteToken(from: linkOrToken) else {
            throw FeishuAPI.APIError(code: -8, message: String(localized: "妙记链接或 Token 无效"))
        }

        let api = FeishuAPI.shared
        let info = try await api.minuteInfo(token: token)

        progressText = String(localized: "正在下载妙记音视频…")
        let file = try await api.downloadMinuteMedia(info, to: FileManager.default.temporaryDirectory)
        defer { try? FileManager.default.removeItem(at: file) }

        progressText = String(localized: "正在导入录音…")
        let before = Set(store.recordings.map(\.id))
        let n = await store.importMedia(urls: [file])
        guard n > 0 else {
            throw FeishuAPI.APIError(code: -9, message: String(localized: "音频导入失败（格式不支持）"))
        }
        guard let rec = store.recordings.first(where: { !before.contains($0.id) }) else {
            throw FeishuAPI.APIError(code: -10, message: String(localized: "导入后找不到这条录音"))
        }

        progressText = String(localized: "正在获取文字记录…")
        if let text = try? await api.minuteTranscript(token: token) {
            let segments = Self.parseSegments(from: text, duration: info.duration)
            let plain = segments.isEmpty ? text : segments.map(\.text).joined(separator: "\n")
            store.setTranscript(plain, segments: segments, for: rec)
        } else {
            // 没拿到飞书文字记录时，按设置自动转写兜底
            store.autoTranscribeAfterImport([rec])
        }
        return rec
    }
}
