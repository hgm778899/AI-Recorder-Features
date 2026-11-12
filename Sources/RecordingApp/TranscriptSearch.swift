import Foundation

/// 转写全文搜索：支持跨分段匹配、命中位置定位、上下跳转。
///
/// 之前的查找只做 `segments.filter { text.contains(q) }`，
/// 关键词被切断在两段之间就搜不到，也没有命中计数与上下跳转。
enum TranscriptSearch {

    /// 搜索模式
    enum Mode: String, CaseIterable, Identifiable {
        /// 精确（子串）
        case plain
        /// 正则表达式
        case regex
        /// 模糊（近似匹配）
        case fuzzy

        var id: String { rawValue }

        var title: String {
            switch self {
            case .plain: return String(localized: "精确")
            case .regex: return String(localized: "正则")
            case .fuzzy: return String(localized: "模糊")
            }
        }

        var icon: String {
            switch self {
            case .plain: return "textformat"
            case .regex: return "asterisk"
            case .fuzzy: return "circle.dotted"
            }
        }
    }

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
        /// 模糊匹配的相似度（0~1），精确/正则为 1
        var score: Double = 1
    }

    /// 搜索错误（正则非法等）
    struct SearchError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// 在分段列表中搜索
    /// - Parameters:
    ///   - query: 关键词（空则无结果）
    ///   - segments: 转写分段
    ///   - fallbackText: 没有分段时用于搜索的全文
    ///   - mode: 搜索模式
    ///   - caseSensitive: 是否区分大小写（仅精确/正则有效）
    static func search(query: String,
                       segments: [TranscriptSegment],
                       fallbackText: String = "",
                       mode: Mode = .plain,
                       caseSensitive: Bool = false) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        var hits: [Hit] = []
        switch mode {
        case .plain:
            hits = plainSearch(query: q, segments: segments, fallbackText: fallbackText,
                               caseSensitive: caseSensitive)
        case .regex:
            hits = regexSearch(query: q, segments: segments, fallbackText: fallbackText,
                               caseSensitive: caseSensitive)
        case .fuzzy:
            hits = fuzzySearch(query: q, segments: segments, fallbackText: fallbackText)
        }

        // 标注序号
        return hits.enumerated().map { idx, hit in
            var h = hit
            h.ordinal = idx + 1
            return h
        }
    }

    // MARK: - 精确匹配

    private static func plainSearch(query: String,
                                    segments: [TranscriptSegment],
                                    fallbackText: String,
                                    caseSensitive: Bool) -> [Hit] {
        let needle = caseSensitive ? query : query.lowercased()
        var hits: [Hit] = []

        if !segments.isEmpty {
            for seg in segments {
                let hay = caseSensitive ? seg.text : seg.text.lowercased()
                var searchStart = hay.startIndex
                while let r = hay.range(of: needle, range: searchStart..<hay.endIndex) {
                    let snippet = String(seg.text[r.lowerBound..<r.upperBound])
                    let context = contextSnippet(seg.text, around: r, radius: 18)
                    hits.append(Hit(segmentID: seg.id, time: seg.time, snippet: snippet, context: context))
                    searchStart = r.upperBound
                    if searchStart >= hay.endIndex { break }
                }
            }
        } else {
            let hay = caseSensitive ? fallbackText : fallbackText.lowercased()
            var searchStart = hay.startIndex
            while let r = hay.range(of: needle, range: searchStart..<hay.endIndex) {
                let context = contextSnippet(fallbackText, around: r, radius: 18)
                hits.append(Hit(segmentID: nil,
                                time: 0,
                                snippet: String(fallbackText[r.lowerBound..<r.upperBound]),
                                context: context))
                searchStart = r.upperBound
                if searchStart >= hay.endIndex { break }
            }
        }
        return hits
    }

    // MARK: - 正则匹配

    /// 正则搜索。非法正则返回空结果（由 `validateRegex` 提前拦截并提示）。
    private static func regexSearch(query: String,
                                    segments: [TranscriptSegment],
                                    fallbackText: String,
                                    caseSensitive: Bool) -> [Hit] {
        var options: NSRegularExpression.Options = []
        if !caseSensitive { options.insert(.caseInsensitive) }
        guard let re = try? NSRegularExpression(pattern: query, options: options) else { return [] }

        var hits: [Hit] = []

        if !segments.isEmpty {
            for seg in segments {
                let ns = seg.text as NSString
                let matches = re.matches(in: seg.text, range: NSRange(location: 0, length: ns.length))
                for m in matches {
                    guard let r = Range(m.range, in: seg.text) else { continue }
                    let snippet = String(seg.text[r])
                    let context = contextSnippet(seg.text, around: r, radius: 18)
                    hits.append(Hit(segmentID: seg.id, time: seg.time, snippet: snippet, context: context))
                }
            }
        } else {
            let ns = fallbackText as NSString
            let matches = re.matches(in: fallbackText, range: NSRange(location: 0, length: ns.length))
            for m in matches {
                guard let r = Range(m.range, in: fallbackText) else { continue }
                let context = contextSnippet(fallbackText, around: r, radius: 18)
                hits.append(Hit(segmentID: nil,
                                time: 0,
                                snippet: String(fallbackText[r]),
                                context: context))
            }
        }
        return hits
    }

    /// 校验正则是否合法，供 UI 提示错误
    static func validateRegex(_ pattern: String) -> SearchError? {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            _ = try NSRegularExpression(pattern: trimmed)
            return nil
        } catch {
            return SearchError(message: String(localized: "正则表达式无效"))
        }
    }

    // MARK: - 模糊匹配

    /// 模糊匹配：允许 1~2 个字符的差异（错字、听写误差）。
    ///
    /// 做法：按 token 切分文本，滑窗比较每个 token 与查询词的编辑距离。
    /// 中文没有空格，因此按「连续汉字串」切分，再对每个串做滑窗子串比较。
    private static func fuzzySearch(query: String,
                                    segments: [TranscriptSegment],
                                    fallbackText: String) -> [Hit] {
        let needle = query.lowercased()
        guard needle.count >= 1 else { return [] }
        // 允许的编辑距离：短词 0，长词 1，≥4 字 2
        let tolerance = needle.count >= 4 ? 2 : (needle.count >= 2 ? 1 : 0)

        var hits: [Hit] = []

        if !segments.isEmpty {
            for seg in segments {
                for (snippet, range) in fuzzyRanges(in: seg.text, needle: needle, tolerance: tolerance) {
                    let context = contextSnippet(seg.text, around: range, radius: 18)
                    hits.append(Hit(segmentID: seg.id, time: seg.time,
                                    snippet: snippet, context: context,
                                    score: similarity(snippet.lowercased(), needle)))
                }
            }
        } else {
            for (snippet, range) in fuzzyRanges(in: fallbackText, needle: needle, tolerance: tolerance) {
                let context = contextSnippet(fallbackText, around: range, radius: 18)
                hits.append(Hit(segmentID: nil, time: 0, snippet: snippet, context: context,
                                score: similarity(snippet.lowercased(), needle)))
            }
        }
        return hits
    }

    /// 在文本中找出所有与 needle 近似匹配的片段（返回 原文片段 + 范围）
    private static func fuzzyRanges(in text: String,
                                    needle: String,
                                    tolerance: Int) -> [(String, Range<String.Index>)] {
        guard !text.isEmpty, !needle.isEmpty else { return [] }
        let chars = Array(text)
        let n = needle.count
        guard n <= chars.count else { return [] }

        var out: [(String, Range<String.Index>)] = []
        var i = 0
        while i <= chars.count - n {
            let window = String(chars[i..<(i + n)])
            if levenshtein(window, needle) <= tolerance {
                let idx = text.index(text.startIndex, offsetBy: i)
                let endIdx = text.index(text.startIndex, offsetBy: i + n)
                out.append((window, idx..<endIdx))
                i += n
            } else {
                i += 1
            }
        }
        return out
    }

    /// 归一化相似度（0~1）
    private static func similarity(_ a: String, _ b: String) -> Double {
        let d = levenshtein(a, b)
        let m = max(a.count, b.count)
        guard m > 0 else { return 1 }
        return max(0, 1 - Double(d) / Double(m))
    }

    /// 编辑距离（Levenshtein），滚动数组实现
    static func levenshtein(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        var curr = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            curr[0] = i
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[y.count]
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
