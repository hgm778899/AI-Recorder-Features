import Foundation
import SwiftUI

/// 分享链接导入服务：接收外部 URL（系统分享 / 二维码扫描 / 粘贴）。
@MainActor
final class TemplateShareImporter: ObservableObject {
    static let shared = TemplateShareImporter()

    /// 最近一次导入的提示
    @Published var lastMessage: String?

    /// 待处理的分享链接（UI 层可观察并弹出导入面板）
    @Published var pendingLink: String?

    private init() {}

    /// 处理外部 URL
    /// - Returns: 是否识别为模板分享链接
    @discardableResult
    func handle(url: URL) -> Bool {
        guard TemplateShareLink.isShareLink(url.absoluteString) else { return false }
        pendingLink = url.absoluteString
        return true
    }

    /// 处理粘贴的文本
    @discardableResult
    func handle(text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TemplateShareLink.isShareLink(t) else { return false }
        pendingLink = t
        return true
    }

    /// 直接导入链接中的模板
    @discardableResult
    func importNow(_ link: String) -> Bool {
        do {
            let templates = try TemplateShareLink.decode(link)
            let n = SummaryTemplateStore.shared.importTemplates(templates)
            if let first = templates.first {
                SummaryTemplateStore.shared.currentID = first.id
                lastMessage = String(localized: "已导入「\(first.name)」")
            }
            pendingLink = nil
            return n > 0
        } catch {
            lastMessage = error.localizedDescription
            return false
        }
    }
}
