import Foundation

/// 自我介绍识别：从转写里找出「我是张三」这类句式，自动给出说话人命名建议。
///
/// 说话人分离后最费时间的往往不是分人，而是给「说话人 1 / 2」起名字。
/// 录音里常有人自报家门，这里扫一遍全文，给出可一键应用的命名建议。
enum SelfIntroDetector {

    /// 一条命名建议：某段里出现了自我介绍 → 建议把该段说话人改名为这个名字
    struct Suggestion: Identifiable, Equatable {
        var id: String { "\(segmentIndex)-\(name)" }
        /// 命中的段落下标
        let segmentIndex: Int
        /// 建议的名字（已清洗）
        let name: String
        /// 原始句子（用于展示）
        let quote: String
        /// 该段说话人（可能为空）
        let speaker: String?
    }

    /// 自报家门的句式
    private static let patterns: [String] = [
        "我是", "我叫", "本人是", "在下是", "这里是", "我这边是", "我呢是"
    ]

    /// 扫描转写段落，返回命名建议（同一名字只保留第一次出现）
    static func detect(in segments: [TranscriptSegment]) -> [Suggestion] {
        var seen = Set<String>()
        var result: [Suggestion] = []

        for (i, seg) in segments.enumerated() {
            guard let name = extractName(from: seg.text) else { continue }
            guard !seen.contains(name) else { continue }
            seen.insert(name)
            result.append(Suggestion(segmentIndex: i,
                                      name: name,
                                      quote: seg.text,
                                      speaker: seg.speaker))
        }
        return result
    }

    /// 从一句话里抽出名字（返回 nil 表示不是自我介绍）
    static func extractName(from text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }

        for prefix in patterns {
            guard let range = t.range(of: prefix) else { continue }
            let after = String(t[range.upperBound...])
            // 名字后面通常跟标点或助词，截到第一个标点为止
            let stopChars = CharacterSet(charactersIn: "，,。.！!？?；;：:、\n\t ")
            let candidate = after.unicodeScalars.prefix(while: { !stopChars.contains($0) })
            let name = String(String.UnicodeScalarView(candidate))
            guard isPlausibleName(name) else { continue }
            return name
        }
        return nil
    }

    /// 名字是否像人名：2…6 个字，且不含 ASCII 数字
    ///
    /// 注意：Swift 的 `Character.isNumber` 对「三」「五」这类汉字数字也返回 true，
    /// 所以这里只按 ASCII 数字判断，否则「张三」「李四」都会被误杀。
    private static func isPlausibleName(_ s: String) -> Bool {
        let chars = Array(s)
        guard (2...6).contains(chars.count) else { return false }
        if chars.contains(where: { $0.isASCII && $0.isNumber }) { return false }
        // 至少要有一个汉字或英文字母
        return chars.contains { $0.isLetter || $0.isChinese }
    }
}

extension Character {
    var isChinese: Bool {
        guard let v = unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
    }
}
