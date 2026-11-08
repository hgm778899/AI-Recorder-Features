import Foundation
import SwiftUI

/// AI 章节标题 + 情绪/语气分析。
@MainActor
enum AIExtras {

    // MARK: 章节标题
    static func chapterTitles(chapters: [Double], segments: [TranscriptSegment], transcript: String) async -> [String] {
        let fallback = chapters.enumerated().map { String(localized: "章节 \($0.offset + 1)") }
        guard chapters.count > 0 else { return [] }
        guard LLMSettings.shared.isConfigured || hasFoundation else { return fallback }

        var excerpts: [String] = []
        for (i, start) in chapters.enumerated() {
            let end = i + 1 < chapters.count ? chapters[i + 1] : .infinity
            let text = segments.filter { $0.time >= start && $0.time < end }.map { $0.text }.joined()
            excerpts.append("\(i + 1). [\(Int(start))s] \(text.prefix(300))")
        }
        let prompt = "下面是一次会议录音按时间分的章节片段。为每章输出一个简短标题（≤12字），每行一个，按序号：\n" + excerpts.joined(separator: "\n")
        var raw: String?
        if LLMSettings.shared.isConfigured {
            raw = try? await LLMClient.chat(system: "你是章节标题生成器，只输出每行一个标题。", user: prompt)
        } else if #available(macOS 26.0, iOS 26.0, *) {
            raw = try? await FoundationModelsBridge.ask(question: prompt, context: transcript)
        }
        guard let raw else { return fallback }
        let lines = raw.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line -> String in
                // 去掉 "1." / "1、" 前缀
                if let r = line.range(of: #"^\d+[\.、\)]\s*"#, options: .regularExpression) {
                    return String(line[r.upperBound...])
                }
                return line
            }
        return lines.count == chapters.count ? lines : fallback
    }

    private static var hasFoundation: Bool {
        if #available(macOS 26.0, iOS 26.0, *) { return true }
        return false
    }

    // MARK: 情绪分析
    struct Sentiment {
        var label: String
        var score: Double   // 0消极 - 1积极
        var note: String
    }

    static func analyzeSentiment(_ text: String) async -> Sentiment {
        let t = String(text.prefix(4000))
        if LLMSettings.shared.isConfigured {
            if let r = try? await LLMClient.chat(
                system: "分析文本情绪。第一行输出一个情绪标签；第二行输出0-100的积极度数字；第三行一句话说明。",
                user: t) {
                let lines = r.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let label = lines.first ?? String(localized: "中性")
                let score = (lines.count > 1 ? Double(lines[1].filter { $0.isNumber }) ?? 50 : 50) / 100
                return Sentiment(label: label, score: min(1, max(0, score)), note: lines.count > 2 ? lines[2] : "")
            }
        }
        return keywordSentiment(t)
    }

    private static func keywordSentiment(_ t: String) -> Sentiment {
        let pos = ["好", "棒", "开心", "满意", "顺利", "成功", "喜欢", "感谢", "不错", "积极"]
        let neg = ["差", "糟", "失望", "问题", "失败", "担心", "困难", "不满", "焦虑", "消极"]
        let p = pos.reduce(0) { $0 + (t.contains($1) ? 1 : 0) }
        let n = neg.reduce(0) { $0 + (t.contains($1) ? 1 : 0) }
        let total = max(1, p + n)
        let score = Double(p) / Double(total)
        let label = p > n ? String(localized: "积极") : (n > p ? String(localized: "消极") : String(localized: "中性"))
        return Sentiment(label: label, score: score, note: String(localized: "基于关键词的本地估算"))
    }
}
