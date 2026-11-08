import Foundation

/// 智能去口头禅：识别孤立的 filler 分段（嗯/啊/那个/um…）并剪掉。
enum FillerRemover {
    static let fillers: Set<String> = [
        "嗯", "啊", "呃", "哦", "唔", "那个", "就是", "然后", "这个",
        "um", "uh", "er", "ah", "hmm", "like", "you know"
    ]

    static func fillerRanges(segments: [TranscriptSegment]) -> [(Double, Double)] {
        var ranges: [(Double, Double)] = []
        for (i, s) in segments.enumerated() {
            let t = s.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let isFiller = fillers.contains(t) || (t.count <= 4 && fillers.contains { t == $0 })
            guard isFiller else { continue }
            let end = i + 1 < segments.count ? segments[i + 1].time : s.time + 0.6
            ranges.append((s.time, max(s.time + 0.1, end)))
        }
        return ranges
    }

    static func remove(url: URL, segments: [TranscriptSegment]) async throws -> (url: URL, removed: Double) {
        let ranges = fillerRanges(segments: segments)
        guard !ranges.isEmpty else {
            throw NSError(domain: "FillerRemover", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "未检测到口头禅分段")])
        }
        return try await AudioEditor.cutRanges(url: url, ranges: ranges)
    }
}
