import Foundation
import NaturalLanguage

/// 语义搜索：用 NLEmbedding 词向量 + 余弦相似度做自然语言检索（纯端侧，不联网）
enum SemanticSearch {

    private static let lock = NSLock()
    private static var cache: [String: [Double]] = [:]
    private static var cacheOrder: [String] = []
    private static let cacheLimit = 500

    static var isAvailable: Bool {
        NLEmbedding.wordEmbedding(for: .simplifiedChinese) != nil ||
        NLEmbedding.wordEmbedding(for: .english) != nil
    }

    /// 把文本编码为向量（优先整句向量，否则词向量平均）
    static func embedding(for text: String) -> [Double]? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty else { return nil }

        lock.lock()
        if let c = cache[cleaned] { lock.unlock(); return c }
        lock.unlock()

        var vector: [Double]? = nil
        for lang in [NLLanguage.simplifiedChinese, .english, .traditionalChinese] {
            if let sentenceEmb = NLEmbedding.sentenceEmbedding(for: lang),
               let v = sentenceEmb.vector(for: cleaned) {
                vector = v
                break
            }
            if let wordEmb = NLEmbedding.wordEmbedding(for: lang),
               let v = averageVector(wordEmb, for: cleaned) {
                vector = v
                break
            }
        }

        if let vector {
            lock.lock()
            if cache[cleaned] == nil {
                cacheOrder.append(cleaned)
                if cacheOrder.count > cacheLimit {
                    let evicted = cacheOrder.removeFirst()
                    cache[evicted] = nil
                }
            }
            cache[cleaned] = vector
            lock.unlock()
        }
        return vector
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, a.count > 0 else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        guard na > 0, nb > 0 else { return 0 }
        return dot / (sqrt(na) * sqrt(nb))
    }

    /// 计算查询与每段文本的相似度，返回 (index, score) 按分数降序
    static func rank(query: String, candidates: [String]) -> [(index: Int, score: Double)] {
        guard let qv = embedding(for: query) else { return [] }
        return candidates.enumerated().compactMap { i, text -> (Int, Double)? in
            guard let cv = embedding(for: text) else { return nil }
            return (i, cosine(qv, cv))
        }.sorted { $0.score > $1.score }
    }

    private static func averageVector(_ emb: NLEmbedding, for text: String) -> [Double]? {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var sum = [Double](repeating: 0, count: emb.dimension)
        var n = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let w = String(text[range])
            if let v = emb.vector(for: w) {
                for i in 0..<sum.count { sum[i] += v[i] }
                n += 1
            }
            return true
        }
        guard n > 0 else { return nil }
        return sum.map { $0 / Double(n) }
    }
}
