import Foundation
import CoreGraphics
import CoreText

/// 文档导出：把转写 + 纪要导出为 Markdown / PDF。
enum DocumentExporter {

    // MARK: - Markdown
    static func markdown(title: String,
                         createdAt: Date,
                         duration: Double,
                         transcript: String,
                         summary: MeetingSummary?,
                         template: SummaryTemplateStore.Template = .meeting) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        var out = "# \(title)\n\n"
        out += "> 录制于 \(f.string(from: createdAt)) · 时长 \(formatDuration(duration))\n\n"
        if let s = summary {
            // 按模板分区标题输出
            let sections = template.sections
            for section in sections {
                switch section {
                case .summary:
                    if !s.headline.isEmpty { out += "## \(section.title)\n\n\(s.headline)\n\n" }
                case .keyPoints:
                    if !s.keyPoints.isEmpty {
                        out += "## \(section.title)\n\n" + s.keyPoints.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
                    }
                case .decisions:
                    if !s.decisions.isEmpty {
                        out += "## \(section.title)\n\n" + s.decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
                    }
                case .actions:
                    if !s.actionItems.isEmpty {
                        out += "## \(section.title)\n\n" + s.actionItems.map { "- [ ] \($0.text)" }.joined(separator: "\n") + "\n\n"
                    }
                case .quotes:
                    if !s.decisions.isEmpty {
                        out += "## \(section.title)\n\n" + s.decisions.map { "> \($0)" }.joined(separator: "\n\n") + "\n\n"
                    }
                }
            }
        }
        out += "## 转写全文\n\n\(transcript)\n"
        return out
    }

    static func exportMarkdown(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Notion 格式
    // Notion 支持 Markdown 粘贴；callout 用 "> [!NOTE]" 语法。
    static func notion(title: String,
                       createdAt: Date,
                       duration: Double,
                       transcript: String,
                       summary: MeetingSummary?,
                       segments: [TranscriptSegment] = []) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        var out = "# \(title)\n\n"
        out += "> [!INFO] 录制于 \(f.string(from: createdAt)) · 时长 \(formatDuration(duration))\n\n"
        if let s = summary {
            if !s.headline.isEmpty {
                out += "## 📌 概要\n\n> [!TIP] \(s.headline)\n\n"
            }
            if !s.keyPoints.isEmpty {
                out += "## 💡 要点\n\n" + s.keyPoints.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            }
            if !s.decisions.isEmpty {
                out += "## ✅ 结论\n\n" + s.decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            }
            if !s.actionItems.isEmpty {
                out += "## ☐ 待办\n\n" + s.actionItems.map { item -> String in
                    let ts = " <sub>\(formatDuration(item.time))</sub>"
                    return "- [ ] \(item.text)\(ts)"
                }.joined(separator: "\n") + "\n\n"
            }
            if !s.keywords.isEmpty {
                out += "## 🏷 关键词\n\n" + s.keywords.map { "`\($0)`" }.joined(separator: " ") + "\n\n"
            }
        }
        // 转写（带时间戳，便于回听定位）
        out += "## 📝 转写全文\n\n"
        if segments.isEmpty {
            out += transcript + "\n"
        } else {
            for (i, seg) in segments.enumerated() {
                let end = (i + 1 < segments.count) ? segments[i + 1].time : duration
                let dur = max(0, end - seg.time)
                let spk = seg.speaker.map { "**\($0)**：" } ?? ""
                out += "\(formatDuration(seg.time)) - \(formatDuration(dur)) \(spk)\(seg.text)\n\n"
            }
        }
        out += "---\n\n<sub>由「AI录音」生成 · \(f.string(from: createdAt))</sub>\n"
        return out
    }

    // MARK: - 飞书格式
    // 飞书云文档支持 Markdown 粘贴；标题用 #，引用用 >，勾选项用 - [ ]。
    static func feishu(title: String,
                       createdAt: Date,
                       duration: Double,
                       transcript: String,
                       summary: MeetingSummary?,
                       segments: [TranscriptSegment] = []) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        var out = "# \(title)\n\n"
        out += "> 录制于 \(f.string(from: createdAt)) · 时长 \(formatDuration(duration))\n\n"

        if let s = summary {
            if !s.headline.isEmpty {
                out += "## 概要\n\n**\(s.headline)**\n\n"
            }
            if !s.keyPoints.isEmpty {
                out += "## 要点\n\n" + s.keyPoints.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            }
            if !s.decisions.isEmpty {
                out += "## 结论\n\n" + s.decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            }
            if !s.actionItems.isEmpty {
                out += "## 待办\n\n" + s.actionItems.map { item in
                    "- [ ] \(item.text) `\(formatDuration(item.time))`"
                }.joined(separator: "\n") + "\n\n"
            }
        }

        out += "## 转写全文\n\n"
        if segments.isEmpty {
            out += transcript + "\n"
        } else {
            // 飞书里按说话人分组更易读
            var currentSpeaker: String?
            for seg in segments {
                let spk = seg.speaker ?? ""
                if spk != currentSpeaker {
                    if currentSpeaker != nil { out += "\n" }
                    out += "**\(spk.isEmpty ? "转写" : spk)**\n"
                    currentSpeaker = spk
                }
                out += "`\(formatDuration(seg.time))` \(seg.text)\n"
            }
            out += "\n"
        }
        out += "---\n\n*由「AI录音」生成*\n"
        return out
    }

    /// 导出 Word（macOS .docx / iOS .rtf，均可被 Word/WPS 打开）
    static func exportWord(title: String, lines: [String], to url: URL) throws {
        let text = title + "\n\n" + lines.joined(separator: "\n")
        let attr = NSAttributedString(string: text)
        let range = NSRange(location: 0, length: attr.length)
        #if os(macOS)
        let data = try attr.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        #else
        let data = try attr.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        #endif
        try data.write(to: url)
    }

    // MARK: - PDF（CoreGraphics，跨平台）
    static func exportPDF(title: String, lines: [String], to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842) // A4
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw NSError(domain: "DocumentExporter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "无法创建 PDF")])
        }
        let margin: CGFloat = 56
        let maxWidth = box.width - margin * 2
        let lineHeight: CGFloat = 18

        // 把长行按宽度折行
        var wrapped: [(String, Bool)] = [] // (text, isTitle)
        wrapped.append((title, true))
        wrapped.append(("", false))
        for line in lines {
            if line.isEmpty { wrapped.append(("", false)); continue }
            wrapped.append(contentsOf: wrap(line, maxWidth: maxWidth, fontSize: 11).map { ($0, false) })
        }

        var y: CGFloat = 0
        func newPage() {
            ctx.beginPDFPage(nil)
            y = box.height - margin
        }
        newPage()

        for (text, isTitle) in wrapped {
            let size: CGFloat = isTitle ? 20 : 11
            if y < margin + lineHeight {
                ctx.endPDFPage()
                newPage()
            }
            if !text.isEmpty {
                let font = CTFontCreateWithName((isTitle ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, size, nil)
                let attrs: [CFString: Any] = [
                    kCTFontAttributeName: font,
                    kCTForegroundColorAttributeName: CGColor(gray: 0.1, alpha: 1)
                ]
                let attr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)!
                let line = CTLineCreateWithAttributedString(attr)
                ctx.textPosition = CGPoint(x: margin, y: y)
                CTLineDraw(line, ctx)
            }
            y -= isTitle ? lineHeight * 1.6 : lineHeight
        }
        ctx.endPDFPage()
        ctx.closePDF()
    }

    private static func wrap(_ text: String, maxWidth: CGFloat, fontSize: CGFloat) -> [String] {
        let font = CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
        var result: [String] = []
        var current = ""
        for ch in text {
            let trial = current + String(ch)
            let attrs: [CFString: Any] = [kCTFontAttributeName: font]
            let attr = CFAttributedStringCreate(kCFAllocatorDefault, trial as CFString, attrs as CFDictionary)!
            let line = CTLineCreateWithAttributedString(attr)
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            if width > maxWidth && !current.isEmpty {
                result.append(current)
                current = String(ch)
            } else {
                current = trial
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.isEmpty ? [""] : result
    }
}
