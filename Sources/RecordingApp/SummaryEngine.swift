import Foundation
import NaturalLanguage

/// 智能纪要：抽取式摘要 + 待办/要点识别（基于 NaturalLanguage，纯端侧，不联网）
struct MeetingSummary {
    var headline: String = ""
    var keyPoints: [String] = []
    var decisions: [String] = []
    var quotes: [String] = []
    var keywords: [String] = []

    struct ActionItem: Identifiable, Equatable {
        var id: String { "\(time)-\(text)" }
        let time: Double
        let text: String
    }
    var actionItems: [ActionItem] = []

    var isEmpty: Bool {
        keyPoints.isEmpty && actionItems.isEmpty && keywords.isEmpty && decisions.isEmpty && quotes.isEmpty
    }
}

enum SummaryEngine {

    private static let stopwords: Set<String> = [
        "的", "了", "是", "我", "你", "他", "她", "它", "们", "在", "有", "和", "就", "不", "都",
        "一", "个", "上", "也", "很", "到", "说", "要", "去", "会", "着", "没", "没有", "看", "好",
        "自己", "这", "那", "吗", "呢", "吧", "啊", "把", "被", "让", "对", "从", "向", "跟", "给",
        "为", "与", "或", "还", "又", "再", "只", "但", "而", "因为", "所以", "然后", "如果", "什么",
        "怎么", "这样", "那样", "现在", "时候", "可以", "可能", "应该", "已经", "非常", "比较",
        "the", "a", "an", "and", "or", "is", "are", "was", "were", "to", "of", "in", "that", "it",
        "we", "you", "they", "this", "for", "on", "with", "as", "at", "be", "by", "not", "but"
    ]

    private static let actionMarkers = [
        "待办", "需要", "记得", "提醒", "别忘了", "要完成", "要处理", "必须", "应该", "下一步",
        "接下来", "之后", "后续", "尽快", "确认", "跟进", "安排", "联系", "发送", "准备", "整理",
        "todo", "to-do", "action item", "need to", "remember to", "follow up", "next step",
        "remind", "don't forget"
    ]

    private static let decisionMarkers = [
        "决定", "确定", "结论", "最终", "达成", "同意", "就这么", "定了", "总结", "因此", "所以",
        "decide", "decision", "conclusion", "agree", "final", "in summary", "therefore"
    ]

    static func summarize(text: String, duration: Double) -> MeetingSummary {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return MeetingSummary() }

        let sentences = splitSentences(cleaned)
        guard !sentences.isEmpty else { return MeetingSummary() }

        var actionItems: [MeetingSummary.ActionItem] = []
        var decisions: [String] = []
        for (i, s) in sentences.enumerated() {
            let lower = s.lowercased()
            if actionMarkers.contains(where: { lower.contains($0) }) {
                let t = estimateTime(index: i, count: sentences.count, duration: duration)
                actionItems.append(MeetingSummary.ActionItem(time: t, text: s))
            }
            if decisionMarkers.contains(where: { lower.contains($0) }) {
                decisions.append(s)
            }
        }

        let keywords = extractKeywords(sentences: sentences)
        let topK = min(6, max(3, sentences.count / 4))
        let keyPoints = scoreSentences(sentences, topK: topK)
        let headline = keyPoints.first ?? sentences.first ?? ""

        return MeetingSummary(
            headline: headline,
            keyPoints: keyPoints,
            decisions: decisions,
            keywords: keywords,
            actionItems: actionItems
        )
    }

    /// 从转写文本生成简短标题（取关键词；无关键词时取首句）
    static func suggestTitle(text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let sentences = splitSentences(cleaned)
        guard !sentences.isEmpty else { return nil }
        let keywords = extractKeywords(sentences: sentences)
        if !keywords.isEmpty {
            return keywords.prefix(2).joined(separator: "·")
        }
        return String((sentences.first ?? "").prefix(20))
    }

    // MARK: - 分句
    private static func splitSentences(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var out: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let s = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            return true
        }
        return out
    }

    // MARK: - 关键词（词频 + 命名实体）
    private static func extractKeywords(sentences: [String]) -> [String] {
        var freq: [String: Int] = [:]
        var entities: [String] = []

        let tagger = NLTagger(tagSchemes: [.nameType])
        for sentence in sentences {
            tagger.string = sentence
            tagger.enumerateTags(in: sentence.startIndex..<sentence.endIndex,
                                 unit: .word, scheme: .nameType) { tag, range in
                if let tag, tag == .personalName || tag == .placeName || tag == .organizationName {
                    let w = String(sentence[range])
                    if w.count >= 2 { entities.append(w) }
                }
                return true
            }
        }

        let tokenizer = NLTokenizer(unit: .word)
        for sentence in sentences {
            tokenizer.string = sentence
            tokenizer.enumerateTokens(in: sentence.startIndex..<sentence.endIndex) { range, _ in
                let w = String(sentence[range])
                let lower = w.lowercased()
                if lower.count >= 2, !stopwords.contains(lower), !entities.contains(w) {
                    freq[lower, default: 0] += 1
                }
                return true
            }
        }

        let top = freq.sorted { $0.value > $1.value }.prefix(10).map { $0.key }
        var result: [String] = []
        for e in entities where !result.contains(e) { result.append(e) }
        for t in top where !result.contains(t) { result.append(t) }
        return Array(result.prefix(10))
    }

    // MARK: - 关键句打分（词频加权 + 位置/长度）
    private static func scoreSentences(_ sentences: [String], topK: Int) -> [String] {
        guard sentences.count > 1 else { return sentences }
        let tf = termFrequencies(sentences.joined(separator: " "))
        let n = sentences.count

        let scored: [(index: Int, text: String, score: Double)] = sentences.enumerated().map { idx, s in
            let words = tokens(s)
            var score = 0.0
            for w in words { score += tf[w] ?? 0 }
            score /= Double(max(1, words.count))
            let posWeight = 1.0 + max(0, 0.5 - Double(idx) / Double(n)) * 0.6
            let lenWeight = (s.count >= 8 && s.count <= 120) ? 1.15 : 0.9
            return (idx, s, score * posWeight * lenWeight)
        }

        let top = scored.sorted { $0.score > $1.score }.prefix(topK)
        return top.sorted { $0.index < $1.index }.map { $0.text }
    }

    private static func termFrequencies(_ text: String) -> [String: Double] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var freq: [String: Int] = [:]
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let w = String(text[range]).lowercased()
            if w.count >= 2, !stopwords.contains(w) { freq[w, default: 0] += 1 }
            return true
        }
        let maxF = Double(freq.values.max() ?? 1)
        return freq.mapValues { Double($0) / maxF }
    }

    private static func tokens(_ sentence: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = sentence
        var out: [String] = []
        tokenizer.enumerateTokens(in: sentence.startIndex..<sentence.endIndex) { range, _ in
            out.append(String(sentence[range]).lowercased())
            return true
        }
        return out
    }

    private static func estimateTime(index: Int, count: Int, duration: Double) -> Double {
        guard duration > 0, count > 1 else { return 0 }
        return Double(index) / Double(count - 1) * duration
    }
}
