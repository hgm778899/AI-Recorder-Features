import Foundation
import SwiftUI

/// 跨录音知识库问答（RAG）：语义检索全部转写 + 大模型综合回答。
///
/// 检索粒度是「片段」而不是整条录音 —— 整条转写很长，塞给模型既贵又稀释信号；
/// 片段级检索能给出精确引用（哪条录音、第几秒）。
@MainActor
enum KnowledgeQA {

    /// 一条检索到的证据（定义在 KnowledgeRetrieval，纯逻辑可测）
    typealias Evidence = KnowledgeRetrieval.Evidence
    typealias SentenceHit = KnowledgeRetrieval.Evidence.SentenceHit

    /// 问答结果
    struct Answer {
        /// 回答正文
        var text: String = ""
        /// 引用的证据
        var evidence: [Evidence] = []
        /// 是否用了大模型（false = 本地检索兜底）
        var usedModel: Bool = false
    }

    /// 对话中的一轮
    struct Turn: Identifiable, Equatable {
        let id = UUID()
        /// 用户问的
        var question: String
        /// 回答的
        var answer: String
        /// 引用的证据
        var evidence: [Evidence] = []
        /// 是否用了大模型
        var usedModel: Bool = false
        /// 时间
        var date: Date = Date()
    }

    /// 多轮会话
    ///
    /// 保留历史问答，让「那他说的具体是什么时候」这类追问能接上上下文。
    struct Conversation {
        /// 历史轮次
        var turns: [Turn] = []
        /// 最近几轮的上下文文本（喂给模型）
        var contextSummary: String = ""

        var isEmpty: Bool { turns.isEmpty }
        var lastAnswer: Turn? { turns.last }
    }

    /// 多轮问答
    ///
    /// - Parameters:
    ///   - question: 本轮问题
    ///   - store: 录音库
    ///   - conversation: 已有会话（nil = 首轮）
    static func answer(question: String,
                       store: RecordingStore,
                       conversation: Conversation? = nil) async throws -> Answer {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            throw NSError(domain: "KnowledgeQA", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "请输入问题")])
        }
        let hasTranscript = store.recordings.contains {
            !($0.transcript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        guard hasTranscript else {
            throw NSError(domain: "KnowledgeQA", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "还没有转写内容，先转写几条录音")])
        }

        // 检索时把上一轮的问题也带上 —— 追问常省略主语，
        // 例如「那他说的具体是什么时候」里的「他」指的是上一轮的话题。
        let searchQuery = conversation?.lastAnswer.map {
            q + " " + $0.question
        } ?? q

        let evidence = KnowledgeRetrieval.retrieve(question: searchQuery, recordings: store.recordings, limit: 6)
        guard !evidence.isEmpty else {
            throw NSError(domain: "KnowledgeQA", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "没有找到相关的内容")])
        }

        let context = evidence.map { e in
            "【\(e.recordingTitle) @ \(formatDuration(e.time))】\n\(e.text)"
        }.joined(separator: "\n\n")

        let instruction = """
        你是知识库问答助手。下面提供多条录音的转写片段。请综合这些资料回答问题，\
        引用时用 [录音标题 @ 时间] 的格式标明来源；资料中没有的不要编造。中文简洁回答。
        """

        if LLMSettings.shared.isConfigured {
            // 组装多轮 messages
            var msgs: [LLMClient.Message] = []
            // 历史轮次（最近 4 轮，避免上下文过长）
            if let conv = conversation {
                for turn in conv.turns.suffix(4) {
                    msgs.append(LLMClient.Message(role: .user, content: turn.question))
                    msgs.append(LLMClient.Message(role: .assistant, content: turn.answer))
                }
            }
            let userContent = """
            资料：
            \(context)

            \(conversation?.contextSummary.isEmpty == false ? "上文摘要：\n\(conversation!.contextSummary)\n\n" : "")
            问题：\(q)
            """
            msgs.append(LLMClient.Message(role: .user, content: userContent))

            let text = try await LLMClient.chat(system: instruction, messages: msgs)
            return Answer(text: text, evidence: evidence, usedModel: true)
        }
        if #available(macOS 26.0, iOS 26.0, *) {
            let text = try await FoundationModelsBridge.ask(question: q, context: context)
            return Answer(text: text, evidence: evidence, usedModel: true)
        }

        // 无模型：本地检索兜底，直接列出最相关的片段
        let lines = evidence.map { e in
            "· [\(e.recordingTitle) @ \(formatDuration(e.time))] \(e.text)"
        }.joined(separator: "\n")
        return Answer(text: String(localized: "（未配置大模型）最相关的片段：\n") + lines,
                      evidence: evidence,
                      usedModel: false)
    }

    /// 追加一轮到会话
    static func append(question: String,
                        answer: Answer,
                        to conversation: Conversation?) -> Conversation {
        var conv = conversation ?? Conversation()
        conv.turns.append(Turn(question: question,
                                answer: answer.text,
                                evidence: answer.evidence,
                                usedModel: answer.usedModel))
        // 上下文摘要：保留最近几轮的关键信息
        conv.contextSummary = conv.turns.suffix(4).map { t in
            "问：\(t.question)\n答：\(t.answer)"
        }.joined(separator: "\n")
        return conv
    }

    /// 问答（语义检索 + 大模型综合）
    static func answer(question: String, store: RecordingStore) async throws -> Answer {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            throw NSError(domain: "KnowledgeQA", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "请输入问题")])
        }
        let hasTranscript = store.recordings.contains {
            !($0.transcript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        guard hasTranscript else {
            throw NSError(domain: "KnowledgeQA", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "还没有转写内容，先转写几条录音")])
        }

        let evidence = KnowledgeRetrieval.retrieve(question: q, recordings: store.recordings, limit: 6)
        guard !evidence.isEmpty else {
            throw NSError(domain: "KnowledgeQA", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "没有找到相关的内容")])
        }

        let context = evidence.map { e in
            "【\(e.recordingTitle) @ \(formatDuration(e.time))】\n\(e.text)"
        }.joined(separator: "\n\n")

        let instruction = """
        你是知识库问答助手。下面提供多条录音的转写片段。请综合这些资料回答问题，\
        引用时用 [录音标题 @ 时间] 的格式标明来源；资料中没有的不要编造。中文简洁回答。
        """

        if LLMSettings.shared.isConfigured {
            let text = try await LLMClient.chat(system: instruction,
                                               user: "资料：\n\(context)\n\n问题：\(q)")
            return Answer(text: text, evidence: evidence, usedModel: true)
        }
        if #available(macOS 26.0, iOS 26.0, *) {
            let text = try await FoundationModelsBridge.ask(question: q, context: context)
            return Answer(text: text, evidence: evidence, usedModel: true)
        }

        // 无模型：本地检索兜底，直接列出最相关的片段
        let lines = evidence.map { e in
            "· [\(e.recordingTitle) @ \(formatDuration(e.time))] \(e.text)"
        }.joined(separator: "\n")
        return Answer(text: String(localized: "（未配置大模型）最相关的片段：\n") + lines,
                      evidence: evidence,
                      usedModel: false)
    }

    // MARK: - 辅助
}
