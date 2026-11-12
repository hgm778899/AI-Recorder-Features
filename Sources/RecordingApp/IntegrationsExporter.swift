import Foundation
import SwiftUI

/// 导出到 Notion / Obsidian / 飞书。
@MainActor
final class Integrations: ObservableObject {
    static let shared = Integrations()

    @Published var notionToken: String { didSet { Keychain.save("notion.token", value: notionToken) } }
    @Published var notionPage: String { didSet { UserDefaults.standard.set(notionPage, forKey: "notion.page") } }
    @Published var feishuWebhook: String { didSet { UserDefaults.standard.set(feishuWebhook, forKey: "feishu.webhook") } }

    init() {
        notionToken = Keychain.read("notion.token") ?? ""
        notionPage = UserDefaults.standard.string(forKey: "notion.page") ?? ""
        feishuWebhook = UserDefaults.standard.string(forKey: "feishu.webhook") ?? ""
    }

    // MARK: Notion
    /// 结构化导出：把纪要/转写拆成 Notion Block（标题、列表、待办勾选框），
    /// 而不是把整篇 Markdown 塞进一个段落（那样会丢掉所有层级）。
    func sendNotion(title: String, markdown: String,
                    summary: MeetingSummary? = nil,
                    segments: [TranscriptSegment] = [],
                    duration: Double = 0,
                    createdAt: Date = Date()) async throws {
        guard !notionToken.isEmpty, !notionPage.isEmpty else {
            throw NSError(domain: "Integrations", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "请先填 Notion Token 和页面 ID")])
        }
        guard let url = URL(string: "https://api.notion.com/v1/pages") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(notionToken)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var children = Self.notionBlocks(summary: summary, segments: segments,
                                         duration: duration, createdAt: createdAt)
        // Notion 单次请求最多 100 个 block，超出则只发摘要部分
        if children.isEmpty {
            children = [Self.notionParagraph(String(markdown.prefix(1800)))]
        }

        let body: [String: Any] = [
            "parent": ["page_id": notionPage],
            "properties": ["title": ["title": [["text": ["content": title]]]]],
            "children": children
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw NSError(domain: "Integrations", code: code,
                          userInfo: [NSLocalizedDescriptionKey: "Notion HTTP \(code): \(String(data: data.prefix(150), encoding: .utf8) ?? "")"])
        }
    }

    // MARK: - 搜索结果 → Notion / 飞书

    /// 把全局搜索结果发送到 Notion。
    ///
    /// 结构：标题 → 统计概览 → 按录音分组的命中列表（每条命中一个 bulleted item，
    /// 附带时间戳，便于回听定位）。
    func sendSearchResultsToNotion(groups: [GlobalSearch.Group],
                                   query: String) async throws {
        guard !notionToken.isEmpty, !notionPage.isEmpty else {
            throw NSError(domain: "Integrations", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "请先填 Notion Token 和页面 ID")])
        }
        guard let url = URL(string: "https://api.notion.com/v1/pages") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(notionToken)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var children: [[String: Any]] = []
        let overview = SearchAggregation.overview(groups: groups)

        // 概览
        children.append(Self.notionCallout(
            String(localized: "共 \(overview.totalHits) 处命中，来自 \(overview.recordingCount) 条录音"),
            emoji: "🔍"))
        if let top = overview.topSource {
            children.append(Self.notionParagraph(
                String(localized: "最活跃：\(top.title)（\(top.count) 处）")))
        }
        children.append(Self.notionParagraph(
            String(localized: "搜索词：\(query)")))

        // 按录音分组
        for group in groups {
            children.append(Self.notionHeading(group.recordingTitle))
            for r in group.results.prefix(20) {
                let line = "\(formatDuration(r.time)) · \(r.snippet) — \(r.context)"
                children.append(Self.notionBulleted(line))
            }
            if group.hitCount > 20 {
                children.append(Self.notionParagraph(
                    String(localized: "还有 \(group.hitCount - 20) 处未列出")))
            }
        }

        // Notion 单次请求最多 100 个 block
        if children.count > 100 { children = Array(children.prefix(100)) }

        let body: [String: Any] = [
            "parent": ["page_id": notionPage],
            "properties": ["title": ["title": [["text": ["content": String(localized: "搜索结果：\(query)")]]]]],
            "children": children
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw NSError(domain: "Integrations", code: code,
                          userInfo: [NSLocalizedDescriptionKey: "Notion HTTP \(code): \(String(data: data.prefix(150), encoding: .utf8) ?? "")"])
        }
    }

    /// 把全局搜索结果发送到飞书（interactive 卡片）
    func sendSearchResultsToFeishu(groups: [GlobalSearch.Group],
                                   query: String) async throws {
        guard !feishuWebhook.isEmpty else {
            throw NSError(domain: "Integrations", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "请先填飞书机器人 Webhook")])
        }
        guard let url = URL(string: feishuWebhook) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let overview = SearchAggregation.overview(groups: groups)
        var elements: [[String: Any]] = []

        func md(_ s: String) -> [String: Any] { ["tag": "markdown", "content": s] }

        elements.append(md("**🔍 搜索结果「\(query)」**"))
        elements.append(md("> 共 \(overview.totalHits) 处命中，来自 \(overview.recordingCount) 条录音"))
        if let top = overview.topSource {
            elements.append(md("**最活跃：** \(top.title)（\(top.count) 处）"))
        }
        elements.append(md("---"))

        for group in groups {
            elements.append(md("**\(group.recordingTitle)** · \(group.hitCount) 处"))
            for r in group.results.prefix(15) {
                elements.append(md("· `\(formatDuration(r.time))` \(r.snippet) — \(r.context)"))
            }
            if group.hitCount > 15 {
                elements.append(md("_还有 \(group.hitCount - 15) 处…_"))
            }
        }

        let card: [String: Any] = [
            "msg_type": "interactive",
            "card": [
                "config": ["wide_screen_mode": true],
                "header": [
                    "template": "blue",
                    "title": ["tag": "plain_text", "content": String(localized: "搜索结果：\(query)")]
                ],
                "elements": elements
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: card)
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard (200...299).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) else {
            throw NSError(domain: "Integrations", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "飞书发送失败")])
        }
    }

    // MARK: - Notion Block 构造

    private static func notionRichText(_ content: String, bold: Bool = false) -> [[String: Any]] {
        var text: [String: Any] = ["content": content]
        if bold { text["annotations"] = ["bold": true] }
        return [["type": "text", "text": text]]
    }

    private static func notionParagraph(_ content: String, bold: Bool = false) -> [String: Any] {
        ["object": "block", "type": "paragraph",
         "paragraph": ["rich_text": notionRichText(content, bold: bold)]]
    }

    private static func notionHeading(_ content: String) -> [String: Any] {
        ["object": "block", "type": "heading_2",
         "heading_2": ["rich_text": notionRichText(content)]]
    }

    private static func notionBulleted(_ content: String) -> [String: Any] {
        ["object": "block", "type": "bulleted_list_item",
         "bulleted_list_item": ["rich_text": notionRichText(content)]]
    }

    private static func notionTodo(_ content: String, checked: Bool = false) -> [String: Any] {
        ["object": "block", "type": "to_do",
         "to_do": ["rich_text": notionRichText(content), "checked": checked]]
    }

    private static func notionCallout(_ content: String, emoji: String) -> [String: Any] {
        ["object": "block", "type": "callout",
         "callout": ["rich_text": notionRichText(content), "icon": ["type": "emoji", "emoji": emoji]]]
    }

    private static func notionBlocks(summary: MeetingSummary?,
                                     segments: [TranscriptSegment],
                                     duration: Double,
                                     createdAt: Date) -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        blocks.append(notionCallout("录制于 \(f.string(from: createdAt)) · 时长 \(formatDuration(duration))", emoji: "🎙️"))

        if let s = summary {
            if !s.headline.isEmpty {
                blocks.append(notionCallout(s.headline, emoji: "📌"))
            }
            if !s.keyPoints.isEmpty {
                blocks.append(notionHeading("💡 要点"))
                blocks.append(contentsOf: s.keyPoints.map { notionBulleted($0) })
            }
            if !s.decisions.isEmpty {
                blocks.append(notionHeading("✅ 结论"))
                blocks.append(contentsOf: s.decisions.map { notionBulleted($0) })
            }
            if !s.actionItems.isEmpty {
                blocks.append(notionHeading("☐ 待办"))
                for item in s.actionItems {
                    blocks.append(notionTodo(item.text))
                }
            }
        }

        if !segments.isEmpty {
            blocks.append(notionHeading("📝 转写全文"))
            for (i, seg) in segments.enumerated() {
                let end = (i + 1 < segments.count) ? segments[i + 1].time : duration
                let dur = max(0, end - seg.time)
                let spk = seg.speaker.map { "\($0)：" } ?? ""
                let line = "\(formatDuration(seg.time)) (\(formatDuration(dur))) \(spk)\(seg.text)"
                blocks.append(notionParagraph(line))
                if blocks.count >= 95 { break }  // 留出余量给 API 限制
            }
        }
        return blocks
    }

    // MARK: 飞书
    /// 发送飞书富文本卡片（interactive 消息），保留标题/要点/待办层级
    func sendFeishu(title: String, text: String,
                    summary: MeetingSummary? = nil,
                    segments: [TranscriptSegment] = [],
                    duration: Double = 0) async throws {
        guard let url = URL(string: feishuWebhook), !feishuWebhook.isEmpty else {
            throw NSError(domain: "Integrations", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "请先填飞书机器人 Webhook")])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let card = Self.feishuCard(title: title, summary: summary, segments: segments,
                                   duration: duration, fallback: text)
        req.httpBody = try JSONSerialization.data(withJSONObject: card)
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard (200...299).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) else {
            throw NSError(domain: "Integrations", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "飞书发送失败")])
        }
    }

    private static func feishuCard(title: String, summary: MeetingSummary?,
                                   segments: [TranscriptSegment], duration: Double,
                                   fallback: String) -> [String: Any] {
        var elements: [[String: Any]] = []

        func md(_ s: String) -> [String: Any] { ["tag": "markdown", "content": s] }

        elements.append(md("**\(title)**"))
        elements.append(md("> 时长 \(formatDuration(duration))"))

        if let s = summary {
            if !s.headline.isEmpty { elements.append(md("**📌 \(s.headline)**")) }
            if !s.keyPoints.isEmpty {
                elements.append(md("**💡 要点**"))
                elements.append(md(s.keyPoints.map { "· \($0)" }.joined(separator: "\n")))
            }
            if !s.decisions.isEmpty {
                elements.append(md("**✅ 结论**"))
                elements.append(md(s.decisions.map { "· \($0)" }.joined(separator: "\n")))
            }
            if !s.actionItems.isEmpty {
                elements.append(md("**☐ 待办**"))
                elements.append(md(s.actionItems.map { "☐ \($0.text)" }.joined(separator: "\n")))
            }
        }

        if !segments.isEmpty {
            elements.append(md("**📝 转写全文**"))
            var currentSpeaker: String?
            var lines: [String] = []
            for seg in segments {
                let spk = seg.speaker ?? ""
                if spk != currentSpeaker {
                    if currentSpeaker != nil {
                        elements.append(md(lines.joined(separator: "\n")))
                        lines = []
                    }
                    lines.append("**\(spk.isEmpty ? "转写" : spk)**")
                    currentSpeaker = spk
                }
                lines.append("`\(formatDuration(seg.time))` \(seg.text)")
            }
            if !lines.isEmpty { elements.append(md(lines.joined(separator: "\n"))) }
        } else if !fallback.isEmpty {
            elements.append(md(String(fallback.prefix(1500))))
        }

        return [
            "msg_type": "interactive",
            "card": [
                "config": ["wide_screen_mode": true],
                "header": [
                    "title": ["tag": "plain_text", "content": title],
                    "template": "blue"
                ],
                "elements": elements
            ]
        ]
    }

    // MARK: Obsidian（写入仓库文件夹）
    func exportObsidian(title: String, markdown: String, to folder: URL) throws {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let dst = folder.appendingPathComponent(safe + ".md")
        try markdown.write(to: dst, atomically: true, encoding: .utf8)
    }
}
