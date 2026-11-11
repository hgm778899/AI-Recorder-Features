import Foundation
import SwiftUI

/// 纪要模板库：不同场景用不同的纪要结构与提示词。
///
/// 会议、访谈、复盘三类场景关注点完全不同：
/// 会议看「决议 + 待办」，访谈看「对方观点 + 原话」，复盘看「做得好的 + 待改进」。
@MainActor
final class SummaryTemplateStore: ObservableObject {
    static let shared = SummaryTemplateStore()

    /// 内置模板
    enum Template: String, CaseIterable, Identifiable {
        case meeting      // 会议
        case interview   // 访谈
        case review       // 复盘

        var id: String { rawValue }

        var title: String {
            switch self {
            case .meeting: return String(localized: "会议")
            case .interview: return String(localized: "访谈")
            case .review: return String(localized: "复盘")
            }
        }

        var icon: String {
            switch self {
            case .meeting: return "person.3.fill"
            case .interview: return "mic.fill"
            case .review: return "arrow.triangle.2.circlepath"
            }
        }

        /// 模板下的分区（用于本地摘要与 UI 展示）
        var sections: [Section] {
            switch self {
            case .meeting:
                return [.summary("概要"), .keyPoints("讨论要点"), .decisions("会议决议"), .actions("待办事项")]
            case .interview:
                return [.summary("访谈概要"), .keyPoints("对方观点"), .quotes("关键原话"), .actions("后续跟进")]
            case .review:
                return [.summary("复盘概要"), .keyPoints("做得好的"), .decisions("待改进项"), .actions("下一步行动")]
            }
        }

        /// 云端模型提示词
        var prompt: String {
            switch self {
            case .meeting:
                return """
                你是专业会议纪要助手。分析录音转写文本，输出：
                1. 一句话概要
                2. 3-6 个要点（每条一行，以「·」开头）
                3. 待办事项（以「☐」开头，没有则省略）
                4. 决策/结论（以「✓」开头，没有则省略）
                简洁精准。
                """
            case .interview:
                return """
                你是专业访谈记录助手。分析这段访谈录音的转写文本，输出：
                1. 一句话概要：受访者是谁、聊了什么
                2. 3-6 个核心观点（每条一行，以「·」开头）
                3. 关键原话（直接引用受访者有信息量的话，以「✓」开头，没有则省略）
                4. 后续跟进事项（以「☐」开头，没有则省略）
                注意区分提问者与受访者，只提炼受访者的观点，不要臆测未提及的信息。
                """
            case .review:
                return """
                你是项目复盘助手。分析这段复盘讨论的转写文本，输出：
                1. 一句话概要：这次复盘的核心结论
                2. 做得好的地方（每条一行，以「·」开头）
                3. 待改进项（以「✓」开头，没有则省略）
                4. 下一步行动（以「☐」开头，要有负责人和时间）
                客观具体，不回避问题。
                """
            }
        }
    }

    /// 纪要分区
    enum Section: Identifiable, Equatable {
        case summary(String)
        case keyPoints(String)
        case decisions(String)
        case actions(String)
        case quotes(String)

        var id: String {
            switch self {
            case .summary(let t): return "summary-" + t
            case .keyPoints(let t): return "points-" + t
            case .decisions(let t): return "decision-" + t
            case .actions(let t): return "action-" + t
            case .quotes(let t): return "quote-" + t
            }
        }

        var title: String {
            switch self {
            case .summary(let t), .keyPoints(let t), .decisions(let t),
                 .actions(let t), .quotes(let t):
                return t
            }
        }

        var icon: String {
            switch self {
            case .summary: return "text.alignleft"
            case .keyPoints: return "list.bullet"
            case .decisions: return "checkmark.seal"
            case .actions: return "checklist"
            case .quotes: return "quote.opening"
            }
        }
    }

    /// 当前选择的模板（全局默认）
    @Published var current: Template {
        didSet { UserDefaults.standard.set(current.rawValue, forKey: "summary.template") }
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: "summary.template") ?? "meeting"
        current = Template(rawValue: raw) ?? .meeting
    }

    /// 生成纪要（带模板）
    func generateSummary(transcript: String, duration: Double) async throws -> MeetingSummary {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIEngine.AIError.empty }

        // 优先云端大模型（已配置 Key）
        if LLMSettings.shared.isConfigured {
            let engine = AIEngine.shared
            engine.isGenerating = true
            defer { engine.isGenerating = false }
            do {
                let raw = try await LLMClient.chat(system: current.prompt,
                                                   user: String(text.prefix(6000)))
                return AIEngine.parseCloudSummary(raw, duration: duration)
            } catch {
                engine.statusText = String(localized: "云端模型出错：\(error.localizedDescription)，已降级")
            }
        }
        if #available(macOS 26.0, iOS 26.0, *), AIEngine.shared.isAvailable {
            let engine = AIEngine.shared
            engine.isGenerating = true
            defer { engine.isGenerating = false }
            do {
                return try await FoundationModelsBridge.generateSummary(text: text, duration: duration)
            } catch {
                engine.statusText = String(localized: "AI 模型出错，已用本地算法兜底")
            }
        }
        return SummaryEngine.summarize(text: text, duration: duration)
    }
}
