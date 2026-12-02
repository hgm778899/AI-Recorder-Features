import Foundation

/// 会议逐人导出（纯逻辑，可测）：按说话人分组生成 Markdown / CSV。
/// 依赖 MeetingStats 的统计口径（发言时长估算、主导度），保证视图与导出数字一致。
enum MeetingExport {

    // MARK: - Markdown

    /// 按人分组的 Markdown 纪要：概览表 + 逐人发言清单
    static func markdown(title: String,
                         createdAt: Date,
                         duration: Double,
                         segments: [TranscriptSegment]) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"

        var out = "# \(title) · 逐人发言\n\n"
        out += "> 录制于 \(f.string(from: createdAt)) · 时长 \(formatDuration(duration))\n\n"

        let stats = MeetingStats.speakerStats(segments: segments, totalDuration: duration)
        guard !stats.isEmpty else {
            // 无说话人标注：整篇转写单列
            let plain = segments.map { $0.text }.joined(separator: "\n")
            return out + "## 转写全文\n\n\(plain)\n"
        }

        let dom = MeetingStats.dominance(stats: stats)
        let interruptions = MeetingStats.interruptionCounts(segments: segments)

        // 概览表
        out += "## 发言概览\n\n"
        out += "| 说话人 | 轮次 | 时长 | 字数 | 语速(字/分) | 主导度 | 打断 |\n"
        out += "|---|---:|---:|---:|---:|---:|---:|\n"
        for s in MeetingStats.rankedByDominance(stats).map(\.stat) {
            let pct = Int(((dom[s.id] ?? 0) * 100).rounded())
            out += "| \(s.id) | \(s.turns) | \(formatDuration(s.seconds)) | \(s.charCount) | \(Int(s.charsPerMinute.rounded())) | \(pct)% | \(interruptions[s.id] ?? 0) |\n"
        }
        out += "\n"

        // 应答对
        let top = MeetingStats.topTransitions(segments: segments, limit: 3)
        if !top.isEmpty {
            out += "## 对话流向\n\n"
            for t in top {
                out += "- \(t.from) → \(t.to)：\(t.count) 次\n"
            }
            out += "\n"
        }

        // 逐人发言清单
        out += "## 逐人发言\n\n"
        for s in MeetingStats.rankedByDominance(stats).map(\.stat) {
            out += "### \(s.id)\n\n"
            for seg in segments where seg.speaker == s.id {
                out += "- `\(formatDuration(seg.time))` \(seg.text)\n"
            }
            out += "\n"
        }
        return out
    }

    // MARK: - CSV

    /// 逐人 CSV：每行一条发言（说话人 / 时间 / 时长 / 内容）
    static func csv(segments: [TranscriptSegment], totalDuration: Double = 0) -> String {
        var rows: [[String]] = [["说话人", "开始", "时长", "内容"]]
        let segs = segments.filter { !($0.speaker ?? "").isEmpty }
        for (i, seg) in segs.enumerated() {
            let dur = MeetingStats.turnDuration(segs, index: i, totalDuration: totalDuration)
            rows.append([seg.speaker ?? "",
                         formatDuration(seg.time),
                         formatDuration(dur),
                         seg.text])
        }
        return Self.renderCSV(rows)
    }

    /// 汇总 CSV：每人一行
    static func summaryCSV(segments: [TranscriptSegment], duration: Double) -> String {
        let stats = MeetingStats.speakerStats(segments: segments, totalDuration: duration)
        let dom = MeetingStats.dominance(stats: stats)
        let interruptions = MeetingStats.interruptionCounts(segments: segments)
        var rows: [[String]] = [["说话人", "轮次", "时长(秒)", "字数", "语速(字/分)", "主导度(%)", "打断次数"]]
        for s in MeetingStats.rankedByDominance(stats).map(\.stat) {
            let pct = Int(((dom[s.id] ?? 0) * 100).rounded())
            rows.append([s.id, String(s.turns), String(Int(s.seconds)),
                         String(s.charCount), String(Int(s.charsPerMinute.rounded())),
                         String(pct), String(interruptions[s.id] ?? 0)])
        }
        return Self.renderCSV(rows)
    }

    // MARK: - CSV 渲染

    /// 字段转义：含逗号/引号/换行时加引号，内部引号翻倍
    static func escape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }

    private static func renderCSV(_ rows: [[String]]) -> String {
        rows.map { $0.map(escape).joined(separator: ",") }.joined(separator: "\n")
    }
}
