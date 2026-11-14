import Foundation

/// 纪要批量导出为「多维表格 CSV」。
///
/// 飞书多维表格 / Notion 数据库 / Excel 都能直接导入 CSV，
/// 一行一条录音，列对应字段，适合做会议台账、复盘表。
enum TableCSVExporter {

    enum ExportError: LocalizedError {
        case noRecords
        case writeFailed

        var errorDescription: String? {
            switch self {
            case .noRecords: return String(localized: "没有可导出的录音")
            case .writeFailed: return String(localized: "CSV 写入失败")
            }
        }
    }

    /// 列定义
    struct Column: Identifiable {
        let id: String
        let title: String
        /// 取值函数
        let value: (RecordingStore.Recording) -> String
    }

    static let columns: [Column] = [
        Column(id: "title", title: "标题") { $0.title },
        Column(id: "date", title: "日期") { rec in
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "yyyy-MM-dd HH:mm"
            return f.string(from: rec.createdAt)
        },
        Column(id: "duration", title: "时长") { rec in formatDuration(rec.duration) },
        Column(id: "size", title: "大小") { $0.sizeText },
        Column(id: "mood", title: "情绪") { $0.mood ?? "" },
        Column(id: "tags", title: "标签") { $0.tags.joined(separator: "、") },
        Column(id: "notes", title: "备注") { $0.notes ?? "" },
        Column(id: "speakers", title: "说话人") { rec in
            var names: [String] = []
            for seg in rec.segments {
                if let n = seg.speaker, !n.isEmpty, !names.contains(n) { names.append(n) }
            }
            return names.joined(separator: "、")
        },
        Column(id: "segments", title: "分段数") { "\($0.segments.count)" },
        Column(id: "transcript", title: "转写全文") { rec in
            // 转写很长时截断，避免 CSV 单元格过大
            let t = rec.transcript ?? ""
            return t.count > 2000 ? String(t.prefix(2000)) + "…" : t
        }
    ]

    /// 生成 CSV 文本（不含 BOM；写文件时由 write() 补 BOM，Excel 打开不乱码）
    static func csv(records: [RecordingStore.Recording],
                    includeHeader: Bool = true) -> String {
        var out = ""
        if includeHeader {
            out += columns.map { escape($0.title) }.joined(separator: ",") + "\r\n"
        }
        for rec in records {
            let row = columns.map { c in escape(c.value(rec)) }.joined(separator: ",")
            out += row + "\r\n"
        }
        return out
    }

    /// 写文件（带 BOM，Excel/飞书多维表格直接识别 UTF-8）
    static func write(records: [RecordingStore.Recording], to url: URL) throws {
        guard !records.isEmpty else { throw ExportError.noRecords }
        var data = Data([0xEF, 0xBB, 0xBF])  // UTF-8 BOM
        data.append(Data(csv(records: records).utf8))
        do {
            try data.write(to: url)
        } catch {
            throw ExportError.writeFailed
        }
    }

    /// 转义单元格：含逗号/引号/换行时用双引号包裹，内部引号翻倍
    private static func escape(_ s: String) -> String {
        let needsQuote = s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r")
        guard needsQuote else { return s }
        let doubled = s.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(doubled)\""
    }
}
