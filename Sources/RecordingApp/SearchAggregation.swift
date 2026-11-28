import Foundation

/// 全局搜索结果的聚合统计。
///
/// 按「时间」和「来源」两个维度聚合：
/// - 时间：按小时（一天内）/ 按天（跨天）分桶，看命中集中在什么时候
/// - 来源：按录音分组，看哪些录音命中最多
enum SearchAggregation {

    /// 时间桶
    struct TimeBucket: Identifiable, Equatable {
        /// 桶标识（小时数或天数）
        let id: Int
        /// 桶标签
        let label: String
        /// 命中数
        var count: Int
    }

    /// 时间粒度
    enum Granularity: String, CaseIterable, Identifiable {
        case hour, day

        var id: String { rawValue }

        var title: String {
            switch self {
            case .hour: return String(localized: "按小时")
            case .day: return String(localized: "按天")
            }
        }
    }

    /// 来源（录音）统计
    struct SourceStat: Identifiable, Equatable {
        let id: UUID
        let title: String
        var count: Int
        /// 该录音内的命中时间（升序）
        var times: [Double]
    }

    /// 按时间聚合。
    ///
    /// 命中时间来自录音内的**秒数**（段内时间），而不是录音日期。
    /// 这对会议录音更有意义：看一天中哪几个小时讨论最密集。
    /// 跨天时按「第几天 + 小时」分桶。
    static func byTime(groups: [GlobalSearch.Group],
                       granularity: Granularity) -> [TimeBucket] {
        var counts: [Int: Int] = [:]

        for group in groups {
            for r in group.results {
                // 秒 → 小时；过滤非有限/负值与异常大值，避免 Int(+inf) 崩溃或超大数组
                guard r.time.isFinite, r.time >= 0 else { continue }
                let hour = Int(r.time / 3600)
                guard hour >= 0, hour < 1_000_000 else { continue }
                switch granularity {
                case .hour:
                    counts[hour, default: 0] += 1
                case .day:
                    counts[hour / 24, default: 0] += 1
                }
            }
        }

        guard !counts.isEmpty else { return [] }

        switch granularity {
        case .hour:
            let maxH = counts.keys.max() ?? 0
            return (0...maxH).map { h in
                TimeBucket(id: h,
                           label: String(format: "%02d:00", h),
                           count: counts[h] ?? 0)
            }
        case .day:
            let maxD = counts.keys.max() ?? 0
            return (0...maxD).map { d in
                TimeBucket(id: d,
                           label: d == 0 ? String(localized: "第 1 天") : String(localized: "第 \(d + 1) 天"),
                           count: counts[d] ?? 0)
            }
        }
    }

    /// 按来源（录音）聚合，按命中数降序
    static func bySource(groups: [GlobalSearch.Group], limit: Int = 8) -> [SourceStat] {
        groups.map { g in
            SourceStat(id: g.recordingID,
                       title: g.recordingTitle,
                       count: g.hitCount,
                       times: g.results.map(\.time).sorted())
        }
        .sorted { $0.count > $1.count }
        .prefix(limit)
        .map { $0 }
    }

    /// 概览统计
    struct Overview: Equatable {
        /// 总命中数
        var totalHits: Int = 0
        /// 涉及录音数
        var recordingCount: Int = 0
        /// 最活跃的录音
        var topSource: SourceStat?
        /// 平均每条录音的命中数
        var averagePerRecording: Double = 0
        /// 命中时间跨度（秒）
        var timeSpan: Double = 0
    }

    /// 计算概览
    static func overview(groups: [GlobalSearch.Group]) -> Overview {
        var o = Overview()
        o.totalHits = GlobalSearch.totalHits(groups)
        o.recordingCount = groups.count
        o.topSource = bySource(groups: groups, limit: 1).first
        o.averagePerRecording = groups.isEmpty ? 0 : Double(o.totalHits) / Double(groups.count)
        let allTimes = groups.flatMap { $0.results.map(\.time) }
        if let lo = allTimes.min(), let hi = allTimes.max() {
            o.timeSpan = hi - lo
        }
        return o
    }

    /// 生成统计摘要文本（用于导出）
    static func summaryText(groups: [GlobalSearch.Group], query: String) -> String {
        let o = overview(groups: groups)
        var lines: [String] = []
        lines.append("总命中：\(o.totalHits) 处")
        lines.append("涉及录音：\(o.recordingCount) 条")
        lines.append(String(format: "平均每条：%.1f 处", o.averagePerRecording))
        if let top = o.topSource {
            lines.append("最活跃：\(top.title)（\(top.count) 处）")
        }
        if o.timeSpan > 0 {
            lines.append("时间跨度：\(formatDuration(o.timeSpan))")
        }

        // 时间分布
        let hours = byTime(groups: groups, granularity: .hour).filter { $0.count > 0 }
        if !hours.isEmpty {
            lines.append("")
            lines.append("时间分布：")
            for b in hours {
                let bar = String(repeating: "█", count: max(1, b.count))
                lines.append("  \(b.label)  \(bar) \(b.count)")
            }
        }

        // 来源分布
        let sources = bySource(groups: groups, limit: 10)
        if !sources.isEmpty {
            lines.append("")
            lines.append("来源分布：")
            for s in sources {
                lines.append("  \(s.title)：\(s.count) 处")
            }
        }
        return lines.joined(separator: "\n")
    }
}
