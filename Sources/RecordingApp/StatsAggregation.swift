import Foundation

/// 统计聚合的共享纯逻辑：iOS `StatsView` 与 macOS `MacStatsDashboard` 共用。
/// 之前两处各写一份时间窗口 / 趋势分桶 / 标签分布，语义漂移且无法测试。
enum StatsAggregation {

    // MARK: - 时间窗口

    /// 按筛选条件过滤后的录音窗口
    static func window(recordings: [RecordingStore.Recording],
                       start: Date, end: Date,
                       filter: StatsFilter?) -> [RecordingStore.Recording] {
        var items = recordings.filter { $0.createdAt >= start && $0.createdAt < end }
        if let filter {
            items = items.filter { matches($0, filter: filter) }
        }
        return items
    }

    static func matches(_ rec: RecordingStore.Recording, filter: StatsFilter) -> Bool {
        switch filter {
        case .tag(let tag):
            return rec.tags.contains(tag)
        case .speaker(let name):
            return rec.segments.contains { $0.speaker == name }
        }
    }

    // MARK: - 趋势分桶

    struct TrendPoint: Equatable {
        let date: Date
        let count: Int
        /// 当桶内录音总时长（分钟，四舍五入）
        let minutes: Int
    }

    /// 时间趋势：按天或按周分桶
    enum TrendUnit: String {
        case day, week

        var title: String {
            switch self {
            case .day: return String(localized: "按天")
            case .week: return String(localized: "按周")
            }
        }
    }

    /// 从 start（含）到 end（不含）按 unit 分桶
    static func trend(recordings: [RecordingStore.Recording],
                      start: Date, end: Date,
                      unit: TrendUnit,
                      calendar: Calendar = .current,
                      now: Date = Date()) -> [TrendPoint] {
        var points: [TrendPoint] = []
        var cursor = start
        // 周分桶时先对齐到所在周起点
        if unit == .week {
            cursor = calendar.dateInterval(of: .weekOfYear, for: start)?.start ?? start
        }
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: end) ?? end
        while cursor < endExclusive {
            let step = unit == .day ? 1 : 7
            let next = calendar.date(byAdding: .day, value: step, to: cursor) ?? endExclusive
            let bucketStart = max(cursor, start)
            let bucketEnd = min(next, endExclusive)
            let items = recordings.filter { $0.createdAt >= bucketStart && $0.createdAt < bucketEnd }
            let total = items.reduce(0.0) { $0 + $1.duration }
            points.append(TrendPoint(date: cursor,
                                     count: items.count,
                                     minutes: Int((total / 60).rounded())))
            cursor = next
        }
        return points
    }

    /// 最近 N 天逐日统计（iOS 30 天视图用）
    struct DayStat: Equatable {
        let label: String
        let count: Int
        let minutes: Int
        let isToday: Bool
    }

    static func lastDays(recordings: [RecordingStore.Recording],
                         days: Int,
                         calendar: Calendar = .current,
                         now: Date = Date(),
                         labelFormat: String = "M/d") -> [DayStat] {
        let fmt = DateFormatter()
        fmt.dateFormat = labelFormat
        var result: [DayStat] = []
        for offset in (0..<days).reversed() {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let sameDay = recordings.filter { calendar.isDate($0.createdAt, inSameDayAs: day) }
            let seconds = sameDay.reduce(0.0) { $0 + $1.duration }
            result.append(DayStat(label: fmt.string(from: day),
                                  count: sameDay.count,
                                  minutes: Int((seconds / 60).rounded()),
                                  isToday: calendar.isDate(day, inSameDayAs: now)))
        }
        return result
    }

    // MARK: - 标签分布

    /// 标签 → 录音数（降序，最多 topN 个）
    static func tagDistribution(recordings: [RecordingStore.Recording],
                                topN: Int = 8) -> [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for r in recordings {
            for t in r.tags { counts[t, default: 0] += 1 }
        }
        return counts.sorted { $0.value > $1.value }.prefix(topN).map { ($0.key, $0.value) }
    }

    // MARK: - 汇总指标

    struct Summary: Equatable {
        let count: Int
        let totalSeconds: Double
        let transcribedCount: Int
        let totalChars: Int

        var avgSeconds: Double { count > 0 ? totalSeconds / Double(count) : 0 }
        /// 平均语速参考：字/分钟（按转写字数与时长估算）
        var charsPerMinute: Double {
            guard totalSeconds > 0 else { return 0 }
            return Double(totalChars) / (totalSeconds / 60)
        }
    }

    static func summary(recordings: [RecordingStore.Recording]) -> Summary {
        let count = recordings.count
        let total = recordings.reduce(0.0) { $0 + $1.duration }
        let transcribed = recordings.filter {
            !($0.transcript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        let chars = transcribed.reduce(0) { $0 + ($1.transcript?.count ?? 0) }
        return Summary(count: count,
                       totalSeconds: total,
                       transcribedCount: transcribed.count,
                       totalChars: chars)
    }

    // MARK: - 一周 × 24 小时热力图

    static func heatmap(recordings: [RecordingStore.Recording],
                        calendar: Calendar = .current) -> [[Int]] {
        var grid = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        for rec in recordings {
            let weekday = calendar.component(.weekday, from: rec.createdAt) - 1
            let hour = calendar.component(.hour, from: rec.createdAt)
            guard (0..<7).contains(weekday), (0..<24).contains(hour) else { continue }
            grid[weekday][hour] += 1
        }
        return grid
    }

    // MARK: - 文本周报（DigestNotifier / 分享用）

    /// 生成指定时间窗口的文本报正文
    static func weeklyDigest(recordings: [RecordingStore.Recording],
                             now: Date = Date(),
                             calendar: Calendar = .current) -> String {
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let recent = recordings.filter { $0.createdAt >= weekAgo }
        let s = summary(recordings: recent)
        var body = "本周录音 \(s.count) 条 · \(formatDuration(s.totalSeconds)) · \(s.totalChars) 字"
        let top = tagDistribution(recordings: recent, topN: 1).first
        if let top {
            body += " · 热门主题：\(top.tag)"
        }
        let items = recent.flatMap { rec -> [String] in
            guard let t = rec.transcript, !t.isEmpty else { return [] }
            return SummaryEngine.summarize(text: t, duration: rec.duration).actionItems.map { $0.text }
        }.prefix(5)
        if !items.isEmpty {
            body += "\n\n本周待办摘要："
            for (i, item) in items.enumerated() {
                body += "\n\(i + 1). \(item)"
            }
        }
        return body
    }
}
