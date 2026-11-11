import Foundation
import SwiftUI
import FoundationModels

/// 2.0 本地 AI 引擎：优先用 Apple Foundation Models（macOS 26+ / iOS 26+）做生成式摘要与问答；
/// 不可用时自动降级到 SummaryEngine 抽取式摘要。
@MainActor
final class AIEngine: ObservableObject {
    static let shared = AIEngine()

    @Published var isGenerating = false
    @Published var isAvailable = false
    @Published var statusText = ""

    enum AIError: LocalizedError {
        case unavailable
        case empty
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .unavailable: return String(localized: "本地 AI 模型不可用（需要 macOS 26+ 且设备支持 Apple Intelligence）")
            case .empty: return String(localized: "没有可分析的内容")
            case .failed(let m): return m
            }
        }
    }

    init() {
        checkAvailability()
    }

    func checkAvailability() {
        if #available(macOS 26.0, iOS 26.0, *) {
            isAvailable = FoundationModelsBridge.isModelAvailable
        } else {
            isAvailable = false
        }
    }

    // MARK: - 生成式纪要
    func generateSummary(transcript: String, duration: Double) async throws -> MeetingSummary {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIError.empty }

        // 优先云端大模型（已配置 Key）
        if LLMSettings.shared.isConfigured {
            isGenerating = true
            defer { isGenerating = false }
            do {
                let raw = try await LLMClient.chat(system: Self.summaryInstruction, user: String(text.prefix(6000)))
                return Self.parseCloudSummary(raw, duration: duration)
            } catch {
                statusText = String(localized: "云端模型出错：\(error.localizedDescription)，已降级")
            }
        }
        if #available(macOS 26.0, iOS 26.0, *), isAvailable {
            isGenerating = true
            defer { isGenerating = false }
            do {
                return try await FoundationModelsBridge.generateSummary(text: text, duration: duration)
            } catch {
                statusText = String(localized: "AI 模型出错，已用本地算法兜底")
                return SummaryEngine.summarize(text: text, duration: duration)
            }
        }
        return SummaryEngine.summarize(text: text, duration: duration)
    }

    static let summaryInstruction = """
    你是专业会议纪要助手。分析录音转写文本，输出：
    1. 一句话概要
    2. 3-6 个要点（每条一行，以「·」开头）
    3. 待办事项（以「☐」开头，没有则省略）
    4. 决策/结论（以「✓」开头，没有则省略）
    简洁精准。
    """

    static func parseCloudSummary(_ raw: String, duration: Double) -> MeetingSummary {
        var headline = ""
        var keyPoints: [String] = []
        var actions: [MeetingSummary.ActionItem] = []
        var decisions: [String] = []
        for line in raw.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if t.hasPrefix("☐") {
                actions.append(.init(time: 0, text: String(t.dropFirst()).trimmingCharacters(in: .whitespaces)))
            } else if t.hasPrefix("✓") {
                decisions.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
            } else if t.hasPrefix("·") || t.hasPrefix("•") || t.hasPrefix("-") {
                keyPoints.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
            } else if headline.isEmpty {
                headline = t
            }
        }
        if keyPoints.isEmpty { keyPoints = [String(raw.prefix(200))] }
        return MeetingSummary(headline: headline, keyPoints: keyPoints,
                              decisions: decisions, keywords: [], actionItems: actions)
    }

    // MARK: - 对录音提问
    func ask(question: String, transcript: String) async throws -> String {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { throw AIError.empty }
        guard !ctx.isEmpty else { throw AIError.empty }

        if LLMSettings.shared.isConfigured {
            isGenerating = true
            defer { isGenerating = false }
            do {
                return try await LLMClient.chat(
                    system: "你是录音内容问答助手。只基于提供的转写文本回答，不要编造；文本没有的信息如实说明。简洁。",
                    user: "录音转写：\n\(String(ctx.prefix(6000)))\n\n问题：\(q)")
            } catch {
                statusText = String(localized: "云端模型出错，已降级")
            }
        }
        if #available(macOS 26.0, iOS 26.0, *), isAvailable {
            isGenerating = true
            defer { isGenerating = false }
            return try await FoundationModelsBridge.ask(question: q, context: ctx)
        }
        return fallbackAnswer(question: q, context: ctx)
    }

    private func fallbackAnswer(question: String, context: String) -> String {
        let sentences = context.components(separatedBy: CharacterSet(charactersIn: "。！？.!?\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let keywords = question.lowercased()
            .components(separatedBy: .whitespaces)
            .filter { $0.count >= 2 }
        let scored = sentences.map { s -> (String, Int) in
            let lower = s.lowercased()
            let score = keywords.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) }
            return (s, score)
        }.sorted { $0.1 > $1.1 }
        let top = scored.prefix(3).filter { $0.1 > 0 }.map { $0.0 }
        if top.isEmpty {
            return String(localized: "（本地 AI 不可用，未找到与问题直接相关的内容。升级到 macOS 26+ 可获得智能问答。）")
        }
        return top.joined(separator: "\n")
    }
}

// MARK: - Foundation Models 桥接（隔离 availability）
@available(macOS 26.0, iOS 26.0, *)
enum FoundationModelsBridge {
    static var isModelAvailable: Bool {
        switch SystemLanguageModel.default.availability {
        case .available: return true
        default: return false
        }
    }

    static func generateSummary(text: String, duration: Double) async throws -> MeetingSummary {
        let session = LanguageModelSession(
            instructions: """
            你是一个专业的会议纪要助手。请分析用户提供的录音转写文本，输出：
            1. 一句话概要
            2. 3-6 个要点（每条一行，以「·」开头）
            3. 待办事项（以「☐」开头，没有则省略）
            4. 决策/结论（以「✓」开头，没有则省略）
            简洁精准。
            """ + "\n" + AILanguage.outputDirective
        )
        let prompt = "以下是录音转写文本（时长约 \(Int(duration)) 秒）：\n\n\(text.prefix(6000))"
        let response = try await session.respond(to: prompt)
        return parseSummary(response.content, duration: duration)
    }

    static func ask(question: String, context: String) async throws -> String {
        let session = LanguageModelSession(
            instructions: """
            你是一个录音内容问答助手。根据用户提供的录音转写文本回答问题。
            只基于文本内容回答，不要编造。如果文本中没有相关信息，请如实说明。
            简洁精准。
            """ + "\n" + AILanguage.outputDirective
        )
        let prompt = "录音转写文本：\n\(context.prefix(6000))\n\n问题：\(question)"
        let response = try await session.respond(to: prompt)
        return response.content
    }

    private static func parseSummary(_ raw: String, duration: Double) -> MeetingSummary {
        var headline = ""
        var keyPoints: [String] = []
        var actions: [MeetingSummary.ActionItem] = []
        var decisions: [String] = []

        for line in raw.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("☐") {
                let text = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                actions.append(MeetingSummary.ActionItem(time: 0, text: text))
            } else if trimmed.hasPrefix("✓") {
                decisions.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
            } else if trimmed.hasPrefix("·") || trimmed.hasPrefix("•") || trimmed.hasPrefix("-") {
                keyPoints.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
            } else if headline.isEmpty {
                headline = trimmed
            }
        }
        if keyPoints.isEmpty { keyPoints = [raw.prefix(200).description] }
        return MeetingSummary(headline: headline, keyPoints: keyPoints,
                              decisions: decisions, keywords: [], actionItems: actions)
    }
}

// MARK: - 2.0 AI 长文生成

/// 长文模板
enum LongFormTemplate: String, CaseIterable, Identifiable {
    case article, email, podcast, notes, mindmap, flashcards, xiaohongshu, koubo, jinju
    var id: String { rawValue }

    var title: String {
        switch self {
        case .article: return String(localized: "公众号文章")
        case .email: return String(localized: "会议纪要邮件")
        case .podcast: return String(localized: "播客 Show Notes")
        case .notes: return String(localized: "学习笔记")
        case .mindmap: return String(localized: "思维导图")
        case .flashcards: return String(localized: "记忆闪卡")
        case .xiaohongshu: return String(localized: "小红书笔记")
        case .koubo: return String(localized: "短视频口播稿")
        case .jinju: return String(localized: "金句卡片")
        }
    }

    var icon: String {
        switch self {
        case .article: return "doc.richtext"
        case .email: return "envelope"
        case .podcast: return "mic.badge.plus"
        case .notes: return "note.text"
        case .mindmap: return "point.3.connected.trianglepath.dotted"
        case .flashcards: return "rectangle.on.rectangle"
        case .xiaohongshu: return "book.closed"
        case .koubo: return "video"
        case .jinju: return "quote.opening"
        }
    }

    var instruction: String {
        switch self {
        case .article:
            return "你是专业编辑。把录音转写改写成一篇结构清晰的公众号文章：标题、引言、分小节正文、结尾。文笔流畅。"
        case .email:
            return "你是行政助理。把录音转写整理成一封会议纪要邮件：主题、与会要点、决议、待办（负责人+时间）、结尾敬语。"
        case .podcast:
            return "你是播客制作人。把录音转写写成播客 show notes：本期简介、时间轴要点、金句、嘉宾观点。"
        case .notes:
            return "你是学习助手。把录音转写整理成学习笔记：核心概念、分点知识、例题/案例、复习问题。"
        case .mindmap:
            return "你是思维导图专家。把录音转写整理成 Markdown 缩进大纲（中心主题 + 多级分支，用 # 和 - 缩进表示层级），便于导入思维导图软件。"
        case .flashcards:
            return "你是记忆卡片制作器。把录音转写提炼成问答闪卡，每行格式「Q: 问题 | A: 答案」，覆盖关键知识点，10-20 张。"
        case .xiaohongshu:
            return "你是小红书爆款博主。把录音内容改写成小红书笔记：吸睛标题（带emoji）、开头钩子、分点干货（带emoji）、结尾互动提问+相关标签。口语化、有种草感。"
        case .koubo:
            return "你是短视频编导。把录音内容压成60秒口播稿：开头抛问题抓注意力、中间三个要点、结尾一句总结+引导关注。口语化、节奏快、可直接念。"
        case .jinju:
            return "你是金句提炼师。从录音中提炼5-10条有传播力的金句/观点，每条独立成行、简短有力、适合做卡片。"
        }
    }
}

extension AIEngine {
    func generateLongForm(template: LongFormTemplate, transcript: String) async throws -> String {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIError.empty }
        if LLMSettings.shared.isConfigured {
            isGenerating = true
            defer { isGenerating = false }
            do {
                return try await LLMClient.chat(system: template.instruction, user: String(text.prefix(8000)))
            } catch {
                statusText = String(localized: "云端模型出错，已降级")
            }
        }
        if #available(macOS 26.0, iOS 26.0, *), isAvailable {
            isGenerating = true
            defer { isGenerating = false }
            return try await FoundationModelsBridge.generateLongForm(
                instruction: template.instruction, text: text)
        }
        return "【\(template.title)】\n\n" + text
    }
}

@available(macOS 26.0, iOS 26.0, *)
extension FoundationModelsBridge {
    static func generateLongForm(instruction: String, text: String) async throws -> String {
        let session = LanguageModelSession(instructions: instruction + "\n" + AILanguage.outputDirective)
        let response = try await session.respond(to: String(text.prefix(8000)))
        return response.content
    }
}
