import Foundation

/// 一条待合成的片段，带上它来自哪条录音。
struct ClipSource {
    let recording: RecordingStore.Recording
    let clip: RecordingClip
}

/// 把多条收藏片段裁剪、拼接成一条高光录音。
/// 单录音合集与跨录音合集共用这套逻辑。
enum ClipCompiler {
    struct Output {
        let url: URL
        let duration: TimeInterval
        let transcript: String?
        let segments: [TranscriptSegment]
        let markers: [RecordingMarker]
    }

    enum CompileError: LocalizedError {
        case noClips
        case saveFailed

        var errorDescription: String? {
            switch self {
            case .noClips: return String(localized: "没有可合成的片段")
            case .saveFailed: return String(localized: "高光合成失败")
            }
        }
    }

    /// - Parameters:
    ///   - sources: 待合成片段；默认按录音时间从早到晚排列，同一录音内按片段起点排列。
    ///   - fileBase: 临时文件名（不含扩展名），便于用户导出时识别。
    ///   - preserveGivenOrder: 为 true 时按传入顺序合成（用户自定义顺序），不再排序。
    static func compile(_ sources: [ClipSource], fileBase: String,
                        preserveGivenOrder: Bool = false) async throws -> Output {
        let filtered = sources.filter { $0.clip.duration > 0.05 }
        let ordered = preserveGivenOrder
            ? filtered
            : filtered.sorted { a, b in
                if a.recording.id == b.recording.id {
                    if a.clip.start != b.clip.start { return a.clip.start < b.clip.start }
                    return a.clip.id.uuidString < b.clip.id.uuidString
                }
                if a.recording.createdAt != b.recording.createdAt {
                    return a.recording.createdAt < b.recording.createdAt
                }
                if a.recording.title != b.recording.title {
                    return a.recording.title < b.recording.title
                }
                return a.clip.start < b.clip.start
            }
        guard !ordered.isEmpty else { throw CompileError.noClips }

        var parts: [URL] = []
        // 无论成功还是失败，都清掉裁剪出的临时片段
        defer {
            for part in parts { try? FileManager.default.removeItem(at: part) }
        }

        var segments: [TranscriptSegment] = []
        var markers: [RecordingMarker] = []
        var offset: Double = 0
        var total: Double = 0

        for source in ordered {
            let clip = source.clip
            let part = try await AudioEditor.trim(url: source.recording.url,
                                                  from: clip.start, to: clip.end)
            parts.append(part)

            for seg in source.recording.segments
            where seg.time >= clip.start && seg.time < clip.end {
                segments.append(TranscriptSegment(
                    time: offset + (seg.time - clip.start),
                    text: seg.text,
                    speaker: seg.speaker
                ))
            }
            markers.append(RecordingMarker(time: offset, name: clip.name))
            offset += clip.duration
            total += clip.duration
        }

        let merged = parts.count == 1
            ? parts[0]
            : try await AudioEditor.merge(urls: parts)

        let safeBase = fileBase.replacingOccurrences(of: "/", with: "-")
        let named = FileManager.default.temporaryDirectory
            .appendingPathComponent(safeBase)
            .appendingPathExtension(merged.pathExtension.isEmpty ? "m4a" : merged.pathExtension)
        try? FileManager.default.removeItem(at: named)
        try FileManager.default.moveItem(at: merged, to: named)

        let transcript = segments.isEmpty ? nil : segments.map { seg in
            if let sp = seg.speaker, !sp.isEmpty { return "[\(sp)] \(seg.text)" }
            return seg.text
        }.joined(separator: "\n")

        return Output(url: named, duration: total, transcript: transcript,
                      segments: segments, markers: markers)
    }
}
