import Foundation

/// 章节标题的本地生成（纯逻辑，可测）。
/// 之前无 LLM 时兜底是「章节 1/2/3」——没有信息量；
/// 本地用关键词滑窗从各章文本提取 2 词标题，离线也有真实可读的章节名。
enum ChapterNamer {

    /// 为每章生成标题。
    /// - Parameters:
    ///   - chapters: 章节起始时间（秒，升序）
    ///   - segments: 转写分段
    ///   - fallbackPrefix: 无法提取关键词时的占位前缀（默认「章节」）
    /// - Returns: 与 chapters 等长的标题数组
    static func localTitles(chapters: [Double],
                            segments: [TranscriptSegment],
                            fallbackPrefix: String = "章节") -> [String] {
        guard !chapters.isEmpty else { return [] }
        return chapters.enumerated().map { i, start in
            let end = i + 1 < chapters.count ? chapters[i + 1] : .infinity
            let text = segments
                .filter { $0.time >= start && $0.time < end }
                .map { $0.text }
                .joined(separator: " ")
            let title = titleFrom(text: text)
            return title ?? "\(fallbackPrefix) \(i + 1)"
        }
    }

    /// 从一段文本提取 ≤12 字标题：取频次最高的前 2 个关键词
    static func titleFrom(text: String, maxLen: Int = 12) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let keywords = topKeywords(in: trimmed, count: 2)
        guard !keywords.isEmpty else { return nil }
        let joined = keywords.joined(separator: "·")
        return joined.count > maxLen ? String(joined.prefix(maxLen)) : joined
    }

    /// 关键词提取：中文 2 字滑窗 + 英文单词，按出现频次排序
    static func topKeywords(in text: String, count: Int) -> [String] {
        var freq: [String: Int] = [:]
        // 英文/数字单词
        let words = text
            .split(whereSeparator: { $0 == " " || $0 == "，" || $0 == "," || $0 == "。" || $0 == "." || $0 == "\n" })
            .map(String.init)
        for w in words where w.count >= 2 {
            let isASCIIWord = w.allSatisfy { $0.isLetter || $0.isNumber } && w.first?.isASCII == true
            if isASCIIWord {
                freq[w.lowercased(), default: 0] += 1
            }
        }
        // 中文 2 字滑窗
        let han = String(text.filter { $0.isCJKCharacter })
        if han.count >= 2 {
            for i in 0...(han.count - 2) {
                let a = han.index(han.startIndex, offsetBy: i)
                let b = han.index(a, offsetBy: 2)
                freq[String(han[a..<b]), default: 0] += 1
            }
        }
        return freq
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(count)
            .map { $0.key }
    }
}
