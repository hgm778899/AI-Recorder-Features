import Foundation

/// 全局搜索结果导出。
///
/// 支持三种格式：
/// - CSV：一行一条命中，适合表格分析
/// - Markdown：带录音标题分组的可读文本
/// - JSON：完整结构，便于二次处理
enum SearchResultExporter {

    enum ExportError: LocalizedError {
        case noResults
        case writeFailed

        var errorDescription: String? {
            switch self {
            case .noResults: return String(localized: "没有可导出的搜索结果")
            case .writeFailed: return String(localized: "导出失败")
            }
        }
    }

    /// 导出格式
    enum Format: String, CaseIterable, Identifiable {
        case csv, markdown, json, pdf, html

        var id: String { rawValue }

        var title: String {
            switch self {
            case .csv: return "CSV"
            case .markdown: return "Markdown"
            case .json: return "JSON"
            case .pdf: return "PDF"
            case .html: return "HTML"
            }
        }

        var icon: String {
            switch self {
            case .csv: return "tablecells"
            case .markdown: return "text.alignleft"
            case .json: return "curlybraces"
            case .pdf: return "doc.richtext"
            case .html: return "globe"
            }
        }

        var fileExtension: String {
            switch self {
            case .csv: return "csv"
            case .markdown: return "md"
            case .json: return "json"
            case .pdf: return "pdf"
            case .html: return "html"
            }
        }
    }

    // MARK: - CSV

    /// CSV 列定义
    private static let csvColumns: [(String, (GlobalSearch.Result) -> String)] = [
        ("录音标题", { $0.recordingTitle }),
        ("时间", { formatDuration($0.time) }),
        ("时间秒", { String(format: "%.1f", $0.time) }),
        ("命中片段", { $0.snippet }),
        ("上下文", { $0.context }),
        ("相似度", { String(format: "%.2f", $0.score) })
    ]

    /// 生成 CSV（UTF-8 BOM + CRLF，Excel / Numbers 直接打开）
    static func csv(groups: [GlobalSearch.Group], query: String) -> String {
        var out = "\u{FEFF}"
        out += csvColumns.map { escape($0.0) }.joined(separator: ",") + "\r\n"
        for group in groups {
            for result in group.results {
                out += csvColumns.map { escape($0.1(result)) }.joined(separator: ",") + "\r\n"
            }
        }
        return out
    }

    // MARK: - Markdown

    /// 生成 Markdown
    static func markdown(groups: [GlobalSearch.Group], query: String) -> String {
        let total = GlobalSearch.totalHits(groups)
        var out = "# 搜索结果：「\(query)」\n\n"
        out += "> 共 \(total) 处命中，来自 \(groups.count) 条录音\n\n"

        // 统计摘要
        out += "## 统计概览\n\n```\n"
        out += SearchAggregation.summaryText(groups: groups, query: query)
        out += "\n```\n\n"

        for group in groups {
            out += "## \(group.recordingTitle)\n\n"
            out += "| 时间 | 片段 | 上下文 |\n"
            out += "| --- | --- | --- |\n"
            for r in group.results {
                out += "| \(formatDuration(r.time)) | \(escapeMarkdown(r.snippet)) | \(escapeMarkdown(r.context)) |\n"
            }
            out += "\n"
        }
        return out
    }

    // MARK: - JSON

    /// 可序列化的导出条目
    private struct ExportEntry: Codable {
        let recordingID: UUID
        let recordingTitle: String
        let time: Double
        let timeText: String
        let snippet: String
        let context: String
        let score: Double
    }

    private struct ExportBundle: Codable {
        let query: String
        let exportedAt: Date
        let totalHits: Int
        let recordingCount: Int
        let stats: Stats
        let entries: [ExportEntry]
    }

    /// 统计摘要（JSON 友好）
    private struct Stats: Codable {
        let averagePerRecording: Double
        let timeSpanSeconds: Double
        let topSourceTitle: String?
        let topSourceCount: Int
        let byHour: [Int: Int]
        let bySource: [String: Int]
    }

    /// 生成 JSON
    static func json(groups: [GlobalSearch.Group], query: String) throws -> Data {
        let entries = groups.flatMap { group in
            group.results.map { r in
                ExportEntry(recordingID: r.recordingID,
                            recordingTitle: r.recordingTitle,
                            time: r.time,
                            timeText: formatDuration(r.time),
                            snippet: r.snippet,
                            context: r.context,
                            score: r.score)
            }
        }
        let overview = SearchAggregation.overview(groups: groups)
        let byHour = SearchAggregation.byTime(groups: groups, granularity: .hour)
            .reduce(into: [Int: Int]()) { $0[$1.id] = $1.count }
        let bySource = SearchAggregation.bySource(groups: groups, limit: 100)
            .reduce(into: [String: Int]()) { $0[$1.title] = $1.count }

        let bundle = ExportBundle(query: query,
                                  exportedAt: Date(),
                                  totalHits: entries.count,
                                  recordingCount: groups.count,
                                  stats: Stats(averagePerRecording: overview.averagePerRecording,
                                               timeSpanSeconds: overview.timeSpan,
                                               topSourceTitle: overview.topSource?.title,
                                               topSourceCount: overview.topSource?.count ?? 0,
                                               byHour: byHour,
                                               bySource: bySource),
                                  entries: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    // MARK: - HTML

    /// HTML 主题配色
    struct HTMLTheme: Equatable, Codable {
        /// 主色（强调色）
        var accent: String = "#0a84ff"
        /// 背景色（留空则跟随系统）
        var background: String = ""
        /// 文字色（留空则跟随系统）
        var foreground: String = ""
        /// 次要文字色（留空用默认）
        var muted: String = ""
        /// 分隔线 / 描边色（留空用默认）
        var line: String = ""
        /// 圆角大小（px）
        var radius: Int = 12
        /// 字体大小（px）
        var fontSize: Int = 15
        /// 是否强制浅色（不跟随系统暗色）
        var forceLight: Bool = false
        /// 是否在导出文件里放「深色模式切换按钮」
        var showToggleButton: Bool = false
        /// 额外自定义 CSS 变量（键值对，直接注入 :root）
        var customVariables: [String: String] = [:]

        /// 从主题名生成（复用 App 的 17 色板）
        static func fromThemeName(_ name: String) -> HTMLTheme {
            let rgb = Theme.paletteRGB(for: name)
            let hex = String(format: "#%02X%02X%02X",
                             Int(rgb.r * 255), Int(rgb.g * 255), Int(rgb.b * 255))
            return HTMLTheme(accent: hex)
        }

        /// 自定义变量的 CSS 片段
        var customCSS: String {
            guard !customVariables.isEmpty else { return "" }
            let lines = customVariables
                .sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value);" }
                .joined(separator: " ")
            return "  \(lines)\n"
        }
    }

    /// 生成 HTML（自包含样式，可直接浏览器打开 / 打印成 PDF）
    static func html(groups: [GlobalSearch.Group], query: String, theme: HTMLTheme = HTMLTheme()) -> String {
        let overview = SearchAggregation.overview(groups: groups)
        let total = GlobalSearch.totalHits(groups)

        var rows = ""
        for group in groups {
            for r in group.results {
                rows += """
                <tr>
                  <td class="rec">\(escapeHTML(group.recordingTitle))</td>
                  <td class="time">\(escapeHTML(formatDuration(r.time)))</td>
                  <td class="snip">\(escapeHTML(r.snippet))</td>
                  <td class="ctx">\(escapeHTML(r.context))</td>
                </tr>
                """
            }
        }

        // 来源排行
        var sourceRows = ""
        let sources = SearchAggregation.bySource(groups: groups, limit: 20)
        for s in sources {
            let pct = overview.totalHits > 0 ? Double(s.count) / Double(overview.totalHits) : 0
            sourceRows += """
            <li><span class="name">\(escapeHTML(s.title))</span>
                <span class="bar">\(SVGCharts.miniBar(ratio: pct, accent: theme.accent))</span>
                <span class="n">\(s.count)</span></li>
            """
        }

        // 时间分布（内嵌 SVG 柱状图）
        let buckets = SearchAggregation.byTime(groups: groups, granularity: .hour)
        let maxCount = max(1, buckets.map(\.count).max() ?? 1)
        let timeBars = buckets.filter { $0.count > 0 }.map {
            ($0.label, $0.count)
        }
        let timeSVG = SVGCharts.barChart(items: timeBars, accent: theme.accent)

        // 分组占比（内嵌 SVG 环形图）
        let groupStats = groups.map { ($0.recordingTitle, $0.hitCount) }
        let donutSVG = SVGCharts.donutChart(items: groupStats, accent: theme.accent)

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>搜索结果：\(escapeHTML(query))</title>
        <style>
          :root { --fg:\(theme.foreground.isEmpty ? "#1a1a1f" : theme.foreground);
                 --muted:\(theme.muted.isEmpty ? "#6b6b76" : theme.muted);
                 --line:\(theme.line.isEmpty ? "#e6e6ec" : theme.line);
                 --accent:\(theme.accent);
                 --radius:\(theme.radius)px; --fs:\(theme.fontSize)px; }
        \(theme.customCSS)\(theme.forceLight ? "" : """
          @media (prefers-color-scheme: dark) {
            :root { --fg:#f2f2f7; --muted:#9a9aa6; --line:#2a2a32; --accent:\(theme.accent); }
          }
          """)
          * { box-sizing: border-box; }
          body { margin:0; padding:32px 20px; background:\(theme.background.isEmpty ? "#fff" : theme.background); color:var(--fg);
                 font:var(--fs)/1.6 -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif; }
          \(theme.background.isEmpty && !theme.forceLight ? "@media (prefers-color-scheme: dark) { body { background:#0d0d12; } }" : "")
          .wrap { max-width: 980px; margin: 0 auto; }
          h1 { font-size: 22px; margin: 0 0 4px; }
          .sub { color: var(--muted); font-size: 13px; margin-bottom: 24px; }
          .stats { display:flex; gap:10px; flex-wrap:wrap; margin-bottom:26px; }
          .tile { flex:1 1 130px; padding:12px 14px; border:1px solid var(--line); border-radius:var(--radius); }
          .tile b { display:block; font-size:20px; font-weight:600; }
          .tile span { color:var(--muted); font-size:12px; }
          h2 { font-size:15px; margin:26px 0 10px; padding-bottom:6px; border-bottom:1px solid var(--line); }
          .charts { display:flex; gap:18px; align-items:flex-start; flex-wrap:wrap; margin-bottom:8px; }
          .charts > * { flex:1 1 320px; min-width:280px; }
          .chart { display:block; overflow:visible; }
          .chart text { font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; }
          table { width:100%; border-collapse: collapse; font-size:13px; }
          th, td { text-align:left; padding:8px 10px; border-bottom:1px solid var(--line); vertical-align:top; }
          th:first-child, td:first-child { border-top-left-radius:var(--radius); border-top-right-radius:var(--radius); }
          th { font-weight:600; color:var(--muted); font-size:12px; }
          td.time { font-family: ui-monospace, Menlo, monospace; color:var(--accent); white-space:nowrap; }
          td.rec { font-weight:500; white-space:nowrap; }
          td.snip { font-weight:600; }
          td.ctx { color:var(--muted); }
          ul.bars { list-style:none; margin:0; padding:0; }
          ul.bars li { display:flex; align-items:center; gap:10px; padding:4px 0; font-size:13px; }
          ul.bars .name { width: 160px; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
          ul.bars .bar { flex:1; display:flex; align-items:center; }
          ul.bars .n { width:36px; text-align:right; color:var(--muted); font-variant-numeric: tabular-nums; }
          footer { margin-top:34px; padding-top:14px; border-top:1px solid var(--line);
                   color:var(--muted); font-size:12px; }
          \(theme.showToggleButton ? """
          #mode-toggle { position:fixed; top:14px; right:14px; z-index:9;
            border:1px solid var(--line); background:transparent; color:var(--fg);
            border-radius:999px; padding:7px 13px; font:inherit; font-size:12px;
            cursor:pointer; display:flex; align-items:center; gap:5px; }
          #mode-toggle:hover { border-color:var(--accent); color:var(--accent); }
          body.dark { --fg:#f2f2f7; --muted:#9a9aa6; --line:#2a2a32;
                      background:\(theme.background.isEmpty ? "#0d0d12" : theme.background); }
          body.light { --fg:#1a1a1f; --muted:#6b6b76; --line:#e6e6ec;
                       background:\(theme.background.isEmpty ? "#ffffff" : theme.background); }
          """ : "")
          @media print { body { padding:0; } .tile, table, .charts { break-inside: avoid; }
                         #mode-toggle { display:none; } }
        </style>
        \(theme.showToggleButton ? "<script>(function(){var b=document.getElementById('mode-toggle');if(!b)return;b.addEventListener('click',function(){var d=document.body.classList.toggle('dark');document.body.classList.remove('light');try{localStorage.setItem('ai-recorder-theme',d?'dark':'light')}catch(e){}});try{var s=localStorage.getItem('ai-recorder-theme');if(s)document.body.classList.add(s)}catch(e){}})();</script>" : "")
        </head>
        <body><div class="wrap">
          \(theme.showToggleButton ? """
          <button id="mode-toggle" type="button" aria-label="切换深色/浅色">
            <span class="ico">◐</span><span class="txt">深色 / 浅色</span>
          </button>
          """ : "")
          <h1>搜索结果：\(escapeHTML(query))</h1>
          <div class="sub">共 \(total) 处命中，来自 \(overview.recordingCount) 条录音 · 导出于 \(escapeHTML(dateText()))</div>

          <div class="stats">
            <div class="tile"><b>\(total)</b><span>处命中</span></div>
            <div class="tile"><b>\(overview.recordingCount)</b><span>条录音</span></div>
            <div class="tile"><b>\(String(format: "%.1f", overview.averagePerRecording))</b><span>平均每条</span></div>
            <div class="tile"><b>\(escapeHTML(formatDuration(overview.timeSpan)))</b><span>时间跨度</span></div>
          </div>

          <h2>图表</h2>
          <div class="charts">
            <div>\(timeSVG)</div>
            <div>\(donutSVG)</div>
          </div>

          <h2>命中明细</h2>
          <table>
            <thead><tr><th>录音</th><th>时间</th><th>片段</th><th>上下文</th></tr></thead>
            <tbody>\(rows)</tbody>
          </table>

          <h2>来源排行</h2>
          <ul class="bars">\(sourceRows)</ul>

          <footer>由「AI录音」导出 · 全部数据仅存本机</footer>
        </div></body></html>
        """
    }

    /// HTML 转义
    static func escapeHTML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// 当前日期文本
    private static func dateText() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date())
    }

    // MARK: - 写文件

    /// 导出到临时目录，返回文件 URL
    static func write(groups: [GlobalSearch.Group],
                       query: String,
                       format: Format,
                       htmlTheme: HTMLTheme = HTMLTheme()) throws -> URL {
        guard !groups.isEmpty else { throw ExportError.noResults }
        let safeQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
        let name = "搜索结果-\(safeQuery.isEmpty ? "未命名" : safeQuery).\(format.fileExtension)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)

        switch format {
        case .csv:
            let text = csv(groups: groups, query: query)
            try text.write(to: url, atomically: true, encoding: .utf8)
        case .markdown:
            let text = markdown(groups: groups, query: query)
            try text.write(to: url, atomically: true, encoding: .utf8)
        case .json:
            let data = try json(groups: groups, query: query)
            try data.write(to: url, options: .atomic)
        case .html:
            let text = html(groups: groups, query: query, theme: htmlTheme)
            try text.write(to: url, atomically: true, encoding: .utf8)
        case .pdf:
            let lines = pdfLines(groups: groups, query: query)
            try DocumentExporter.exportPDF(title: String(localized: "搜索结果：\(query)"),
                                          lines: lines, to: url)
        }
        return url
    }

    /// 生成 PDF 用的行（复用 DocumentExporter 的 CoreText 渲染）
    private static func pdfLines(groups: [GlobalSearch.Group], query: String) -> [String] {
        var lines: [String] = []
        let o = SearchAggregation.overview(groups: groups)
        lines.append("共 \(o.totalHits) 处命中，来自 \(o.recordingCount) 条录音")
        lines.append("平均每条 \(String(format: "%.1f", o.averagePerRecording)) 处 · 时间跨度 \(formatDuration(o.timeSpan))")
        if let top = o.topSource {
            lines.append("最活跃：\(top.title)（\(top.count) 处）")
        }
        lines.append("")

        for group in groups {
            lines.append("▍\(group.recordingTitle) · \(group.hitCount) 处")
            for r in group.results {
                lines.append("  \(formatDuration(r.time))  \(r.snippet)  —  \(r.context)")
            }
            lines.append("")
        }
        return lines
    }

    // MARK: - 转义

    /// CSV 字段转义（标准双引号包裹，内部引号翻倍）
    static func escape(_ value: String) -> String {
        let v = value.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Markdown 转义（表格单元格里的竖线与换行）
    static func escapeMarkdown(_ value: String) -> String {
        value.replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
