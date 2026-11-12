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
        case csv, markdown, json

        var id: String { rawValue }

        var title: String {
            switch self {
            case .csv: return "CSV"
            case .markdown: return "Markdown"
            case .json: return "JSON"
            }
        }

        var icon: String {
            switch self {
            case .csv: return "tablecells"
            case .markdown: return "text.alignleft"
            case .json: return "curlybraces"
            }
        }

        var fileExtension: String {
            switch self {
            case .csv: return "csv"
            case .markdown: return "md"
            case .json: return "json"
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

    // MARK: - 写文件

    /// 导出到临时目录，返回文件 URL
    static func write(groups: [GlobalSearch.Group],
                       query: String,
                       format: Format) throws -> URL {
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
        }
        return url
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
