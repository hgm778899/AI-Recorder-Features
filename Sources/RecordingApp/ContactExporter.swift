import Foundation

/// 聚类结果导出为联系人（vCard 3.0）。
///
/// 生成的 .vcf 可直接用「通讯录」打开导入；
/// 每个人带上备注（出现在哪些录音、说了多少话），方便事后核对。
enum ContactExporter {

    enum ExportError: LocalizedError {
        case noClusters
        case writeFailed

        var errorDescription: String? {
            switch self {
            case .noClusters: return String(localized: "没有可导出的说话人")
            case .writeFailed: return String(localized: "导出失败")
            }
        }
    }

    /// 导出为 vCard 文本
    /// - Parameters:
    ///   - clusters: 聚类结果
    ///   - includeNotes: 是否带上备注（来源录音 / 说话时长）
    static func vCard(clusters: [SpeakerClustering.Cluster],
                      includeNotes: Bool = true) -> String {
        var out = ""
        for c in clusters {
            out += "BEGIN:VCARD\n"
            out += "VERSION:3.0\n"
            out += "N:\(escapeVC(c.name));;;\n"
            out += "FN:\(escapeVC(c.name))\n"
            // 聚类里没有真实邮箱/电话，用备注承载来源信息
            out += "ORG:AI录音\n"
            if includeNotes {
                let sources = c.samples.map { "\($0.rawSpeaker)" }.joined(separator: "、")
                let note = String(localized: "出现在 \(c.recordingCount) 条录音 · 说话 \(formatDuration(c.totalDuration)) · 来源：\(sources)")
                out += "NOTE:\(escapeVC(note))\n"
            }
            out += "END:VCARD\n"
        }
        return out
    }

    /// 写出 .vcf 文件
    static func write(clusters: [SpeakerClustering.Cluster],
                      includeNotes: Bool = true) throws -> URL {
        guard !clusters.isEmpty else { throw ExportError.noClusters }
        let text = vCard(clusters: clusters, includeNotes: includeNotes)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("说话人通讯录.vcf")
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else {
            throw ExportError.writeFailed
        }
        return url
    }

    /// 导出为 CSV（表格软件可读）
    static func csv(clusters: [SpeakerClustering.Cluster]) -> String {
        var out = "\u{FEFF}"
        out += "\"姓名\",\"录音数\",\"说话时长\",\"来源说话人\"\r\n"
        for c in clusters {
            let sources = c.samples.map { "\($0.rawSpeaker)" }.joined(separator: "、")
            let row = [
                escapeCSV(c.name),
                escapeCSV("\(c.recordingCount)"),
                escapeCSV(formatDuration(c.totalDuration)),
                escapeCSV(sources)
            ].joined(separator: ",")
            out += row + "\r\n"
        }
        return out
    }

    /// 写出 CSV 文件
    static func writeCSV(clusters: [SpeakerClustering.Cluster]) throws -> URL {
        guard !clusters.isEmpty else { throw ExportError.noClusters }
        let text = csv(clusters: clusters)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("说话人清单.csv")
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else {
            throw ExportError.writeFailed
        }
        return url
    }

    // MARK: - 转义

    /// vCard 字段转义（逗号、分号、反斜杠、换行、回车）
    static func escapeVC(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// CSV 字段转义
    static func escapeCSV(_ value: String) -> String {
        let v = value.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
