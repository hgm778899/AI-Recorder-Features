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
    func sendNotion(title: String, markdown: String) async throws {
        guard !notionToken.isEmpty, !notionPage.isEmpty else {
            throw NSError(domain: "Integrations", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "请先填 Notion Token 和页面 ID")])
        }
        guard let url = URL(string: "https://api.notion.com/v1/pages") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(notionToken)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "parent": ["page_id": notionPage],
            "properties": ["title": ["title": [["text": ["content": title]]]]],
            "children": [[
                "object": "block", "type": "paragraph",
                "paragraph": ["rich_text": [["type": "text", "text": ["content": String(markdown.prefix(1900))]]]]
            ]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw NSError(domain: "Integrations", code: code,
                          userInfo: [NSLocalizedDescriptionKey: "Notion HTTP \(code): \(String(data: data.prefix(150), encoding: .utf8) ?? "")"])
        }
    }

    // MARK: 飞书
    func sendFeishu(title: String, text: String) async throws {
        guard let url = URL(string: feishuWebhook), !feishuWebhook.isEmpty else {
            throw NSError(domain: "Integrations", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "请先填飞书机器人 Webhook")])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "msg_type": "text", "content": ["text": title + "\n" + String(text.prefix(1500))]
        ])
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard (200...299).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) else {
            throw NSError(domain: "Integrations", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "飞书发送失败")])
        }
    }

    // MARK: Obsidian（写入仓库文件夹）
    func exportObsidian(title: String, markdown: String, to folder: URL) throws {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let dst = folder.appendingPathComponent(safe + ".md")
        try markdown.write(to: dst, atomically: true, encoding: .utf8)
    }
}
