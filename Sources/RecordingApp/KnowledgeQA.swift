import Foundation
import SwiftUI

/// 跨录音知识库问答（RAG）：语义检索全部转写 + 大模型综合回答。
///
/// 检索粒度是「片段」而不是整条录音 —— 整条转写很长，塞给模型既贵又稀释信号；
/// 片段级检索能给出精确引用（哪条录音、第几秒）。
@MainActor
enum KnowledgeQA {

    /// 一条检索到的证据
    struct Evidence: Identifiable, Equatable {
        let id = UUID()
        /// 来源录音 id
        let recordingID: UUID
        /// 来源录音标题
        let recordingTitle: String
        /// 片段时间（秒）
        let time: Double
        /// 片段文本
        let text: String
        /// 语义相关度
        var score: Double = 0
        /// 片段内的句子级命中（精确到句子）
        var sentences: [SentenceHit] = []
        /// 片段时长（秒）—— 用于把句子偏移换算成时间戳
        var duration: Double = 0

        /// 句子级命中
        struct SentenceHit: Identifiable, Equatable {
            let id = UUID()
            /// 句子在片段内的偏移（字符数）
            var offset: Int
            /// 句子文本
            var text: String
            /// 该句的相关度
            var score: Double = 0
            /// 句子在片段内的起始时间（秒）—— 由偏移按字数比例推算
            var time: Double = 0
        }
    }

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

        let evidence = retrieve(question: searchQuery, recordings: store.recordings, limit: 6)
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

    /// 检索片段（语义 + 关键词混合）
    ///
    /// - Parameters:
    ///   - question: 问题
    ///   - recordings: 录音列表
    ///   - limit: 最多返回几条
    static func retrieve(question: String,
                         recordings: [RecordingStore.Recording],
                         limit: Int = 5) -> [Evidence] {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        // 切出候选片段
        var candidates: [Evidence] = []
        for rec in recordings {
            let segs = rec.segments
            if segs.isEmpty {
                // 没有分段：整条转写按段落切
                let text = rec.transcript ?? ""
                guard !text.isEmpty else { continue }
                for chunk in splitParagraphs(text) {
                    candidates.append(Evidence(recordingID: rec.id,
                                               recordingTitle: rec.title,
                                               time: 0,
                                               text: chunk))
                }
            } else {
                for (i, seg) in segs.enumerated() {
                    let t = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty else { continue }
                    // 片段时长：到下一段为止（最后一段到录音结束）
                    let end = (i + 1 < segs.count) ? segs[i + 1].time : rec.duration
                    let dur = max(0.5, end - seg.time)
                    candidates.append(Evidence(recordingID: rec.id,
                                               recordingTitle: rec.title,
                                               time: seg.time,
                                               text: t,
                                               duration: dur))
                }
            }
        }
        guard !candidates.isEmpty else { return [] }

        // 语义打分
        var scored = candidates
        if SemanticSearch.isAvailable {
            let ranked = SemanticSearch.rank(query: q, candidates: candidates.map(\.text))
            for item in ranked {
                scored[item.index].score = item.score
            }
        }

        // 关键词加分（问题里的词出现在片段里，加分）
        let keywords = extractKeywords(q)
        for i in scored.indices {
            let hitCount = keywords.filter { scored[i].text.contains($0) }.count
            scored[i].score += Double(hitCount) * 0.15
        }

        // 排序：分数降序，同分按录音时间（新的靠前）
        let order = scored.indices.sorted { i, j in
            if abs(scored[i].score - scored[j].score) > 0.0001 {
                return scored[i].score > scored[j].score
            }
            return scored[i].recordingTitle < scored[j].recordingTitle
        }

        var results = order.prefix(limit).map { scored[$0] }

        // 句子级精化：把每条证据拆成句子，算出最相关的句子与它的时间戳
        if SemanticSearch.isAvailable {
            for i in results.indices {
                results[i].sentences = rankSentences(in: results[i].text,
                                                    query: q,
                                                    baseTime: results[i].time,
                                                    duration: results[i].duration)
            }
        }

        return results
    }

    /// 句子级排序：把文本切成句子，按相关度排序（最多返回 3 句）
    ///
    /// - Parameters:
    ///   - text: 片段文本
    ///   - query: 查询词
    ///   - baseTime: 片段起始时间（秒）
    ///   - duration: 片段时长（秒），用于按字数比例把偏移换算成时间
    static func rankSentences(in text: String,
                              query: String,
                              baseTime: Double = 0,
                              duration: Double = 0) -> [Evidence.SentenceHit] {
        let sentences = splitSentences(text)
        let totalChars = max(1, text.count)

        /// 把字符偏移换算成时间：按句子在片段中的字数比例线性插值
        func timeAt(_ offset: Int) -> Double {
            guard duration > 0 else { return baseTime }
            let ratio = Double(offset) / Double(totalChars)
            return baseTime + min(duration, max(0, ratio) * duration)
        }

        guard sentences.count > 1 else {
            // 整段就是一句
            guard let s = sentences.first else { return [] }
            return [Evidence.SentenceHit(offset: 0, text: s.text,
                                        score: sentenceScore(s.text, query: query),
                                        time: baseTime)]
        }
        let keywords = extractKeywords(query)
        var hits: [Evidence.SentenceHit] = sentences.map { s in
            Evidence.SentenceHit(offset: s.offset,
                                 text: s.text,
                                 score: sentenceScore(s.text, query: query, keywords: keywords),
                                 time: timeAt(s.offset))
        }
        // 只保留有信号的句子，取前 3
        let matched = hits.filter { $0.score > 0 }.sorted { $0.score > $1.score }
        if matched.isEmpty { return [] }
        return Array(matched.prefix(3)).sorted { $0.offset < $1.offset }
    }

    /// 单句相关度：关键词命中 + 语义相似度
    private static func sentenceScore(_ sentence: String,
                                       query: String,
                                       keywords: [String]? = nil) -> Double {
        let kws = keywords ?? extractKeywords(query)
        var score = 0.0
        let hits = kws.filter { sentence.contains($0) }.count
        score += Double(hits) * 0.2
        if let v = SemanticSearch.embedding(for: sentence),
           let qv = SemanticSearch.embedding(for: query) {
            score += cosine(qv, v) * 0.8
        }
        return score
    }

    /// 余弦相似度
    private static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        let denom = (na * nb).squareRoot()
        guard denom > 0 else { return 0 }
        return max(0, min(1, dot / denom))
    }

    /// 句子切分（保留偏移量）
    private static func splitSentences(_ text: String) -> [(offset: Int, text: String)] {
        let separators: Set<Character> = [".", "!", "?", "。", "！", "？", ";", "；", "\n"]
        var out: [(offset: Int, text: String)] = []
        var current = ""
        var start = 0
        var idx = 0
        for ch in text {
            current.append(ch)
            idx += 1
            if separators.contains(ch) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 4 {
                    out.append((offset: start, text: trimmed))
                }
                start = idx
                current = ""
            }
        }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 4 {
            out.append((offset: start, text: trimmed))
        }
        return out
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

        let evidence = retrieve(question: q, recordings: store.recordings, limit: 6)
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

    /// 按空行切段
    private static func splitParagraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 8 }
    }

    /// 从问题里抽关键词（中文按 2-4 字滑窗，英文按单词）
    private static func extractKeywords(_ q: String) -> [String] {
        var out: [String] = []
        // 英文单词
        let words = q.split(whereSeparator: { $0 == " " || $0 == "，" || $0 == "," || $0 == "?" || $0 == "？" || $0 == "。" })
            .map(String.init)
            .filter { $0.count >= 2 && $0.allSatisfy { $0.isLetter || $0.isNumber } }
        out.append(contentsOf: words)
        // 中文 2 字滑窗
        let han = q.filter { $0.isCJKCharacter }
        if han.count >= 2 {
            for i in 0...(han.count - 2) {
                let idx = han.index(han.startIndex, offsetBy: i)
                let end = han.index(idx, offsetBy: 2)
                out.append(String(han[idx..<end]))
            }
        }
        return Array(Set(out))
    }
}

extension Character {
    /// 是否是 CJK 汉字
    var isCJKCharacter: Bool {
        guard let u = unicodeScalars.first else { return false }
        switch u.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF:
            return true
        default:
            return false
        }
    }
}
