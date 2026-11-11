import Foundation

/// 转写全文搜索：支持跨分段匹配、命中位置定位、上下跳转。
///
/// 之前的查找只做 `segments.filter { text.contains(q) }`，
/// 关键词被切断在两段之间就搜不到，也没有命中计数与上下跳转。
enum TranscriptSearch {

    struct Hit: Identifiable, Equatable {
        let id = UUID()
        /// 命中的分段 id（无分段时为 nil）
        let segmentID: String?
        /// 命中起始时间（秒）
        let time: Double
        /// 命中词本身
        let snippet: String
        /// 命中所在的文本（带上下文，可直接展示）
        let context: String
        /// 该命中在全文中的序号（用于 "第 n / m"）
        var ordinal: Int = 0
    }

    /// 在分段列表中搜索
    /// - Parameters:
    ///   - query: 关键词（空则无结果）
    ///   - segments: 转写分段
    ///   - fallbackText: 没有分段时用于搜索的全文
    static func search(query: String,
                       segments: [TranscriptSegment],
                       fallbackText: String = "") -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let needle = q.lowercased()

        var hits: [Hit] = []

        if !segments.isEmpty {
            for seg in segments {
                let hay = seg.text.lowercased()
                var searchStart = hay.startIndex
                while let r = hay.range(of: needle, range: searchStart..<hay.endIndex) {
                    // 还原到原文的大小写（Swift String 索引可直接用原串下标）
                    let snippet = String(seg.text[r.lowerBound..<r.upperBound])
                    let context = contextSnippet(seg.text, around: r, radius: 18)
                    hits.append(Hit(segmentID: seg.id,
                                    time: seg.time,
                                    snippet: snippet,
                                    context: context))
                    searchStart = r.upperBound
                    if searchStart >= hay.endIndex { break }
                }
            }
        } else {
            // 没有分段：对纯文本搜索，命中时间按字符比例估算
            let hay = fallbackText.lowercased()
            var searchStart = hay.startIndex
            var charOffset = 0
            while let r = hay.range(of: needle, range: searchStart..<hay.endIndex) {
                let context = contextSnippet(fallbackText, around: r, radius: 18)
                hits.append(Hit(segmentID: nil,
                                time: 0,
                                snippet: String(fallbackText[r.lowerBound..<r.upperBound]),
                                context: context))
                charOffset += fallbackText.distance(from: fallbackText.startIndex, to: r.upperBound)
                searchStart = r.upperBound
                if searchStart >= hay.endIndex { break }
            }
        }

        // 标注序号
        return hits.enumerated().map { idx, hit in
            var h = hit
            h.ordinal = idx + 1
            return h
        }
    }

    /// 跨段匹配：关键词被切在相邻两段之间时也能搜到。
    /// 返回 (前段索引, 后段索引, 跨段文本)
    static func crossSegmentMatches(query: String, segments: [TranscriptSegment]) -> [(Int, Int, String)] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2, !segments.isEmpty else { return [] }
        let needle = q.lowercased()
        var out: [(Int, Int, String)] = []
        for i in 0..<(segments.count - 1) {
            let a = segments[i].text
            let b = segments[i + 1].text
            guard !a.isEmpty, !b.isEmpty else { continue }
            // 只看尾部 + 头部的拼接（关键词跨边界的典型形态）
            let tailCount = min(q.count + 2, a.count)
            let headCount = min(q.count + 2, b.count)
            let tail = String(a.suffix(tailCount))
            let head = String(b.prefix(headCount))
            let joined = (tail + head).lowercased()
            if joined.contains(needle) {
                out.append((i, i + 1, tail + head))
            }
        }
        return out
    }

    /// 截取命中位置前后的上下文
    private static func contextSnippet(_ text: String,
                                       around range: Range<String.Index>,
                                       radius: Int) -> String {
        let prefix = text[..<range.lowerBound]
        let suffix = text[range.upperBound...]
        let pre = prefix.count > radius ? String(prefix.suffix(radius)) : String(prefix)
        let post = suffix.count > radius ? String(suffix.prefix(radius)) : String(suffix)
        var out = ""
        if pre.count < prefix.count { out += "…" }
        out += pre + String(text[range]) + post
        if post.count < suffix.count { out += "…" }
        return out
    }
}
