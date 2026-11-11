import Foundation
#if os(macOS)
import AppKit
#endif

/// 导出：音频文件 / SRT 字幕 / 纯文本
enum ExportHelper {

    // MARK: - 字幕文本
    static func srt(from segments: [TranscriptSegment], fallbackDuration: Double = 0,
                    includeSpeaker: Bool = true) -> String {
        guard !segments.isEmpty else { return "" }
        var out = ""
        for (i, seg) in segments.enumerated() {
            let start = seg.time
            let end: Double
            if i + 1 < segments.count {
                end = max(start + 0.6, segments[i + 1].time)
            } else {
                end = max(start + 0.6, fallbackDuration > start ? fallbackDuration : start + 2.0)
            }
            out += "\(i + 1)\n"
            out += "\(timestamp(start)) --> \(timestamp(end))\n"
            let speakerPrefix = (includeSpeaker ? seg.speaker.map { "[\($0)] " } : nil) ?? ""
            out += "\(speakerPrefix)\(seg.text)\n\n"
        }
        return out
    }

    /// WebVTT 字幕（HTML5 播放器通用）
    static func vtt(from segments: [TranscriptSegment], fallbackDuration: Double = 0,
                    includeSpeaker: Bool = true) -> String {
        guard !segments.isEmpty else { return "" }
        var out = "WEBVTT\n\n"
        for (i, seg) in segments.enumerated() {
            let start = seg.time
            let end: Double
            if i + 1 < segments.count {
                end = max(start + 0.6, segments[i + 1].time)
            } else {
                end = max(start + 0.6, fallbackDuration > start ? fallbackDuration : start + 2.0)
            }
            out += "\(i + 1)\n"
            out += "\(vttTimestamp(start)) --> \(vttTimestamp(end))\n"
            let speakerPrefix = (includeSpeaker ? seg.speaker.map { "[\($0)] " } : nil) ?? ""
            out += "\(speakerPrefix)\(seg.text)\n\n"
        }
        return out
    }

    /// 按说话人分组的纯文本（会议记录格式）
    static func groupedText(from segments: [TranscriptSegment],
                            includeTimestamp: Bool = true) -> String {
        guard !segments.isEmpty else { return "" }
        var out = ""
        var currentSpeaker: String?
        for seg in segments {
            let spk = seg.speaker ?? ""
            if spk != currentSpeaker {
                if currentSpeaker != nil { out += "\n" }
                out += spk.isEmpty ? "未标注\n" : "\(spk)\n"
                currentSpeaker = spk
            }
            let ts = includeTimestamp ? "[\(formatClock(seg.time))] " : ""
            out += "\(ts)\(seg.text)\n"
        }
        return out
    }

    private static func formatClock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private static func timestamp(_ seconds: Double) -> String {
        let ms = Int((max(0, seconds) * 1000).rounded())
        let h = ms / 3_600_000
        let m = (ms % 3_600_000) / 60_000
        let s = (ms % 60_000) / 1000
        let milli = ms % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, milli)
    }

    private static func vttTimestamp(_ seconds: Double) -> String {
        let ms = Int((max(0, seconds) * 1000).rounded())
        let h = ms / 3_600_000
        let m = (ms % 3_600_000) / 60_000
        let s = (ms % 60_000) / 1000
        let milli = ms % 1000
        return String(format: "%02d:%02d:%02d.%03d", h, m, s, milli)
    }

    // MARK: - 保存面板
    #if os(macOS)
    /// 选择导出音频的位置
    static func askAudioDestination(defaultName: String, ext: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(defaultName).\(ext)"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = []
        panel.title = "导出音频"
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 选择导出字幕的位置
    static func askSubtitleDestination(defaultName: String, ext: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(defaultName).\(ext)"
        panel.canCreateDirectories = true
        panel.title = "导出字幕"
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 选择批量导出的文件夹
    static func askFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "导出到这里"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    #endif

    // MARK: - 单条导出
    enum ExportError: LocalizedError {
        case noDestination
        case noTranscript
        case copyFailed

        var errorDescription: String? {
            switch self {
            case .noDestination: return String(localized: "没有选择导出位置")
            case .noTranscript: return String(localized: "这条录音还没有转写内容")
            case .copyFailed: return String(localized: "文件写入失败")
            }
        }
    }

    /// 导出音频（复制到目标位置）
    static func exportAudio(recording: RecordingStore.Recording, to destination: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        do {
            try fm.copyItem(at: recording.url, to: destination)
        } catch {
            throw ExportError.copyFailed
        }
    }

    /// 导出字幕（有分段导出 SRT/VTT，否则导出 TXT）
    @discardableResult
    static func exportSubtitle(recording: RecordingStore.Recording, to destination: URL) throws -> String {
        let text: String
        let ext = destination.pathExtension.lowercased()
        if ext == "srt" {
            guard !recording.segments.isEmpty else { throw ExportError.noTranscript }
            text = srt(from: recording.segments, fallbackDuration: recording.duration)
        } else if ext == "vtt" {
            guard !recording.segments.isEmpty else { throw ExportError.noTranscript }
            text = vtt(from: recording.segments, fallbackDuration: recording.duration)
        } else if ext == "txt" && !recording.segments.isEmpty {
            text = groupedText(from: recording.segments)
        } else {
            guard let t = recording.transcript, !t.isEmpty else { throw ExportError.noTranscript }
            text = t
        }
        do {
            try text.write(to: destination, atomically: true, encoding: .utf8)
        } catch {
            throw ExportError.copyFailed
        }
        return text
    }
}
