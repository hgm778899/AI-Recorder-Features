import Foundation

/// 统计周报的 HTML 导出（纯逻辑，可测）。
/// 自包含样式 + 内嵌 SVG 图表，可直接浏览器打开 / 打印成 PDF / 分享。
/// 数据聚合全部委托 `StatsAggregation`（与两个统计视图同源）。
enum StatsReportExporter {

    /// 生成指定时间范围的 HTML 周报/月报
    /// - Parameters:
    ///   - recordings: 全部录音（内部按窗口过滤）
    ///   - start: 窗口起点（含）
    ///   - end: 窗口终点（不含）
    ///   - title: 报表标题
    ///   - accent: 主色（hex）
    static func html(recordings: [RecordingStore.Recording],
                     start: Date, end: Date,
                     title: String = "录音周报",
                     accent: String = "#0a84ff",
                     now: Date = Date()) -> String {
        let items = StatsAggregation.window(recordings: recordings,
                                            start: start, end: end, filter: nil)
        let summary = StatsAggregation.summary(recordings: items)
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日"
        let rangeText = "\(df.string(from: start)) – \(df.string(from: end.addingTimeInterval(-1)))"

        // 趋势柱状图（按天）
        let trend = StatsAggregation.trend(recordings: items, start: start, end: end,
                                           unit: .day, now: now)
        let trendBars = trend
            .filter { $0.count > 0 }
            .map { (label: Self.shortLabel($0.date), value: $0.minutes) }
        let trendSVG = SVGCharts.barChart(items: trendBars, accent: accent)

        // 标签环形图
        let tags = StatsAggregation.tagDistribution(recordings: items, topN: 6)
            .map { (label: $0.tag, value: $0.count) }
        let tagSVG = tags.isEmpty ? "" : SVGCharts.donutChart(items: tags, accent: accent)

        // 跨录音说话人聚合（会议维度）
        let speakers = MeetingStats.crossRecordingStats(recordings: items)
        var speakerHTML = ""
        for s in speakers.prefix(8) {
            let pct = s.seconds / max(1, speakers.reduce(0.0) { $0 + $1.seconds })
            speakerHTML += """
            <tr><td>\(escapeHTML(s.id))</td>
            <td class="mono">\(escapeHTML(formatDuration(s.seconds)))</td>
            <td class="mono">\(s.turns)</td>
            <td class="mono">\(s.recordings)</td>
            <td class="mono">\(s.interruptions)</td>
            <td class="mono">\(Int((pct * 100).rounded()))%</td></tr>
            """
        }
        let speakerSection = speakers.isEmpty ? "" : """
        <h2>说话人参与度（\(speakers.count) 人）</h2>
        <table>
          <tr><th>说话人</th><th>发言时长</th><th>轮次</th><th>覆盖录音</th><th>打断</th><th>时长占比</th></tr>
          \(speakerHTML)
        </table>
        """

        // 待办摘要（摘要引擎联动）
        let todos = items
            .sorted { $0.createdAt > $1.createdAt }
            .flatMap { rec -> [(rec: String, text: String)] in
                guard let t = rec.transcript, !t.isEmpty else { return [] }
                return SummaryEngine.summarize(text: t, duration: rec.duration)
                    .actionItems.map { (rec.title, $0.text) }
            }
        var todoHTML = ""
        for item in todos.prefix(10) {
            todoHTML += """
            <li><span class="src">\(escapeHTML(item.rec))</span>\(escapeHTML(item.text))</li>
            """
        }
        let todoSection = todos.isEmpty ? "" : """
        <h2>待办摘要（\(todos.count) 条）</h2>
        <ol class="todos">\(todoHTML)</ol>
        """

        // 录音清单
        var listHTML = ""
        for rec in items.sorted(by: { $0.createdAt > $1.createdAt }) {
            let mark = rec.transcript?.isEmpty == false ? "✓" : "—"
            listHTML += """
            <tr><td>\(escapeHTML(rec.title))</td>
            <td class="mono">\(escapeHTML(formatDuration(rec.duration)))</td>
            <td class="mono">\(escapeHTML(rec.sizeText))</td>
            <td class="mono center">\(mark)</td></tr>
            """
        }

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <title>\(escapeHTML(title)) \(escapeHTML(rangeText))</title>
        <style>
          :root { --accent: \(accent); }
          body { font-family: -apple-system, "PingFang SC", sans-serif; margin: 32px auto;
                 max-width: 720px; color: #1d1d1f; line-height: 1.6; }
          h1 { font-size: 24px; margin-bottom: 2px; }
          .range { color: #86868b; font-size: 13px; margin-bottom: 24px; }
          .metrics { display: flex; gap: 12px; flex-wrap: wrap; margin-bottom: 24px; }
          .metric { flex: 1; min-width: 120px; background: #f5f5f7; border-radius: 12px;
                    padding: 12px 16px; }
          .metric .v { font-size: 22px; font-weight: 600; font-variant-numeric: tabular-nums; }
          .metric .k { font-size: 12px; color: #86868b; }
          h2 { font-size: 16px; margin: 28px 0 10px; }
          .chart { color: #1d1d1f; }
          ol.todos li { margin-bottom: 6px; }
          ol.todos .src { color: var(--accent); font-weight: 600; margin-right: 8px; }
          table { width: 100%; border-collapse: collapse; font-size: 13px; }
          th, td { text-align: left; padding: 6px 8px; border-bottom: 1px solid #e8e8ed; }
          th { color: #86868b; font-weight: 500; font-size: 12px; }
          td.mono { font-variant-numeric: tabular-nums; }
          td.center { text-align: center; }
          footer { margin-top: 32px; color: #86868b; font-size: 11px; }
        </style>
        </head>
        <body>
        <h1>\(escapeHTML(title))</h1>
        <div class="range">\(escapeHTML(rangeText))</div>

        <div class="metrics">
          <div class="metric"><div class="v">\(summary.count)</div><div class="k">录音条数</div></div>
          <div class="metric"><div class="v">\(escapeHTML(formatDuration(summary.totalSeconds)))</div><div class="k">总时长</div></div>
          <div class="metric"><div class="v">\(summary.transcribedCount)</div><div class="k">已转写</div></div>
          <div class="metric"><div class="v">\(summary.totalChars)</div><div class="k">转写字数</div></div>
        </div>

        <h2>时长趋势（分钟/天）</h2>
        \(trendSVG.isEmpty ? "<p>本时段暂无录音</p>" : trendSVG)

        \(tags.isEmpty ? "" : "<h2>主题分布</h2>" + tagSVG)

        \(speakerSection)

        \(todoSection)

        <h2>录音清单</h2>
        <table>
          <tr><th>标题</th><th>时长</th><th>大小</th><th>转写</th></tr>
          \(listHTML)
        </table>

        <footer>由「录音」App 生成 · 数据仅保存在本机</footer>
        </body>
        </html>
        """
    }

    /// 趋势图 x 轴短标签（M/d）
    private static func shortLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f.string(from: date)
    }

    /// HTML 转义
    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
