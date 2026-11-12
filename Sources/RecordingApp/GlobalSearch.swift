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
        /// 语义相关度（语义排序时填充，0~1）
        var semanticScore: Double = 0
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

    /// 排序方式
    enum SortMode: String, CaseIterable, Identifiable {
        /// 时间顺序（默认）
        case time
        /// 语义相关度（自然语言匹配含义）
        case semantic

        var id: String { rawValue }

        var title: String {
            switch self {
            case .time: return String(localized: "时间")
            case .semantic: return String(localized: "语义")
            }
        }

        var icon: String {
            switch self {
            case .time: return "clock"
            case .semantic: return "sparkles"
            }
        }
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

    /// 按语义相关度重新排序命中结果。
    ///
    /// 精确/正则/模糊模式先筛出候选，再用 NLEmbedding 计算「命中上下文」与查询词的
    /// 语义相似度，重排组内与组间顺序 —— 让「说法不同但意思相同」的命中排到前面。
    ///
    /// - Parameters:
    ///   - groups: 搜索结果
    ///   - query: 查询词
    ///   - isSemanticAvailable: NLEmbedding 是否可用（不可用时原样返回）
    /// - Returns: 重排后的分组（新增 `semanticScore` 字段）
    static func sortBySemantic(_ groups: [Group],
                                query: String,
                                isSemanticAvailable: Bool) -> [Group] {
        guard isSemanticAvailable, !query.isEmpty else { return groups }

        // 收集所有命中，计算语义分数
        var flat: [(groupIndex: Int, resultIndex: Int, text: String)] = []
        for (gi, g) in groups.enumerated() {
            for (ri, r) in g.results.enumerated() {
                flat.append((gi, ri, r.context.isEmpty ? r.snippet : r.context))
            }
        }
        guard !flat.isEmpty else { return groups }

        let ranked = SemanticSearch.rank(query: query, candidates: flat.map(\.text))
        var scores: [String: Double] = [:]
        for item in ranked {
            let key = "\(item.index)"
            scores[key] = item.score
        }

        // 写回分数并重排
        var newGroups = groups
        for (gi, gi2) in groups.indices.enumerated() {
            var results = groups[gi].results
            for (ri, _) in results.enumerated() {
                let key = "\(flat.firstIndex { $0.groupIndex == gi && $0.resultIndex == ri } ?? 0)"
                results[ri].semanticScore = scores[key] ?? 0
            }
            newGroups[gi2].results = results
        }

        // 组内按语义分降序（分数相同则按时间）
        for i in newGroups.indices {
            newGroups[i].results.sort {
                if abs($0.semanticScore - $1.semanticScore) > 0.0001 {
                    return $0.semanticScore > $1.semanticScore
                }
                return $0.time < $1.time
            }
        }

        // 组间按「组内最高分」降序，同分按命中数、再按时间
        newGroups.sort { a, b in
            let aTop = a.results.first?.semanticScore ?? 0
            let bTop = b.results.first?.semanticScore ?? 0
            if abs(aTop - bTop) > 0.0001 { return aTop > bTop }
            if a.hitCount != b.hitCount { return a.hitCount > b.hitCount }
            return a.createdAt > b.createdAt
        }
        return newGroups
    }

    /// 把命中转成「录音 → 分段 id + 时间」的跳转信息
    static func jumpTarget(_ result: Result) -> (recordingID: UUID, segmentID: String?, time: Double) {
        (result.recordingID, result.segmentID, result.time)
    }
}
