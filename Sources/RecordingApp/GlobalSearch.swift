import Foundation

/// 跨录音全局搜索：在所有录音的转写全文中检索。
///
/// 与单条录音内的 `TranscriptSearch` 复用同一套匹配逻辑（精确/正则/模糊），
/// 但结果带上录音来源，可跨录音跳转。
enum GlobalSearch {

    /// 一条全局命中
    struct Result: Identifiable, Equatable {
        let id = UUID()
        /// 所属录音 id
        let recordingID: UUID
        /// 录音标题
        let recordingTitle: String
        /// 命中的分段 id（无分段时为 nil）
        let segmentID: String?
        /// 命中时间（秒）
        let time: Double
        /// 命中片段
        let snippet: String
        /// 带上下文的文本
        var context: String
        /// 相似度（模糊模式）
        var score: Double = 1
    }

    /// 按录音聚合的命中组
    struct Group: Identifiable, Equatable {
        let recordingID: UUID
        let recordingTitle: String
        var results: [Result]
        /// 录音日期（用于分组显示）
        var createdAt: Date = Date()

        var id: UUID { recordingID }
        var hitCount: Int { results.count }
    }

    /// 搜索全部录音
    /// - Parameters:
    ///   - query: 关键词
    ///   - recordings: 录音列表
    ///   - mode: 匹配模式
    ///   - caseSensitive: 区分大小写
    ///   - limit: 每条录音最多保留的命中数（避免长录音刷屏）
    static func search(query: String,
                       recordings: [RecordingStore.Recording],
                       mode: TranscriptSearch.Mode = .plain,
                       caseSensitive: Bool = false,
                       limit: Int = 50) -> [Group] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        var groups: [Group] = []

        for rec in recordings {
            let segments = rec.segments
            let text = rec.transcript ?? ""

            // 优先用分段（有时间戳可跳转）；否则退回全文
            let hits = TranscriptSearch.search(query: q,
                                               segments: segments,
                                               fallbackText: segments.isEmpty ? text : "",
                                               mode: mode,
                                               caseSensitive: caseSensitive)
            guard !hits.isEmpty else { continue }

            let results = hits.prefix(limit).map { hit in
                Result(recordingID: rec.id,
                       recordingTitle: rec.title,
                       segmentID: hit.segmentID,
                       time: hit.time,
                       snippet: hit.snippet,
                       context: hit.context,
                       score: hit.score)
            }
            groups.append(Group(recordingID: rec.id,
                                recordingTitle: rec.title,
                                results: Array(results),
                                createdAt: rec.createdAt))
        }

        // 命中多的排前面，同数按时间新的排前面
        return groups.sorted {
            if $0.hitCount != $1.hitCount { return $0.hitCount > $1.hitCount }
            return $0.createdAt > $1.createdAt
        }
    }

    /// 总命中数
    static func totalHits(_ groups: [Group]) -> Int {
        groups.reduce(0) { $0 + $1.hitCount }
    }

    /// 把命中转成「录音 → 分段 id + 时间」的跳转信息
    static func jumpTarget(_ result: Result) -> (recordingID: UUID, segmentID: String?, time: Double) {
        (result.recordingID, result.segmentID, result.time)
    }
}
