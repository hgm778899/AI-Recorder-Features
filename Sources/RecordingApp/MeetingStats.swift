import Foundation

/// 会议逐人发言统计（纯逻辑，可测）。
/// 输入带说话人的转写分段，产出每人统计、轮转序列、打断检测与主导度评分。
/// 之前 PlayerView 的说话人视图只有「名字→分段」的扁平映射，没有量化分析。
enum MeetingStats {

    // MARK: - 每人统计

    struct SpeakerStat: Equatable, Identifiable {
        let id: String          // 说话人名
        var turns: Int          // 发言轮次
        var seconds: Double     // 总发言时长（估算：段间隔）
        var charCount: Int      // 字数
        var firstTime: Double   // 首次发言时间
        var lastTime: Double    // 末次发言时间

        /// 平均语速参考（字/分钟；时长为 0 时 0）
        var charsPerMinute: Double {
            seconds > 0 ? Double(charCount) / (seconds / 60) : 0
        }
    }

    /// 单段发言的持续时长：到下一段开始为止，但不超过合理上限（识别分段不是精确边界）。
    /// 末段在已知录音总长时收敛到总长，避免「发言时长超过录音时长」。
    static func turnDuration(_ segments: [TranscriptSegment], index: Int,
                             totalDuration: Double = 0, cap: Double = 30) -> Double {
        let seg = segments[index]
        let end: Double
        if index + 1 < segments.count {
            end = segments[index + 1].time
        } else if totalDuration > seg.time {
            end = totalDuration
        } else {
            end = seg.time + cap
        }
        return min(cap, max(0.5, end - seg.time))
    }

    static func speakerStats(segments: [TranscriptSegment],
                             totalDuration: Double = 0) -> [SpeakerStat] {
        var order: [String] = []
        var stats: [String: SpeakerStat] = [:]
        for (i, seg) in segments.enumerated() {
            let name = seg.speaker ?? ""
            guard !name.isEmpty else { continue }
            if stats[name] == nil {
                order.append(name)
                stats[name] = SpeakerStat(id: name, turns: 0, seconds: 0, charCount: 0,
                                          firstTime: seg.time, lastTime: seg.time)
            }
            var s = stats[name]!
            s.turns += 1
            s.seconds += turnDuration(segments, index: i, totalDuration: totalDuration)
            s.charCount += seg.text.count
            s.lastTime = max(s.lastTime, seg.time)
            stats[name] = s
        }
        // 未标注说话人的分段不参与统计（保持排序稳定：按首次发言顺序）
        return order.compactMap { stats[$0] }
    }

    // MARK: - 主导度

    /// 主导度评分：时长占比与轮次占比各占一半（0~1）
    static func dominance(stats: [SpeakerStat]) -> [String: Double] {
        let totalSeconds = stats.reduce(0.0) { $0 + $1.seconds }
        let totalTurns = stats.reduce(0) { $0 + $1.turns }
        var out: [String: Double] = [:]
        for s in stats {
            let timePart = totalSeconds > 0 ? s.seconds / totalSeconds : 0
            let turnPart = totalTurns > 0 ? Double(s.turns) / Double(totalTurns) : 0
            out[s.id] = (timePart + turnPart) / 2
        }
        return out
    }

    /// 按主导度降序排序（同分按轮次降序；再同则按名字稳定序）
    static func rankedByDominance(_ stats: [SpeakerStat]) -> [(stat: SpeakerStat, dominance: Double)] {
        let dom = dominance(stats: stats)
        return stats
            .map { (stat: $0, dominance: dom[$0.id] ?? 0) }
            .sorted {
                if abs($0.dominance - $1.dominance) > 0.0001 { return $0.dominance > $1.dominance }
                if $0.stat.turns != $1.stat.turns { return $0.stat.turns > $1.stat.turns }
                return $0.stat.id < $1.stat.id
            }
    }

    // MARK: - 对话轮转

    /// 发言轮转矩阵：transition[from][to] = 次数（连续同一人不计）
    static func transitions(segments: [TranscriptSegment]) -> [String: [String: Int]] {
        var out: [String: [String: Int]] = [:]
        var last: String?
        for seg in segments {
            let name = seg.speaker ?? ""
            guard !name.isEmpty else { continue }
            if let prev = last, prev != name {
                out[prev, default: [:]][name, default: 0] += 1
            }
            last = name
        }
        return out
    }

    /// 最常见的应答对（谁最常接谁的话），按次数降序
    static func topTransitions(segments: [TranscriptSegment], limit: Int = 3)
        -> [(from: String, to: String, count: Int)] {
        let matrix = transitions(segments: segments)
        var pairs: [(String, String, Int)] = []
        for (from, row) in matrix {
            for (to, n) in row { pairs.append((from, to, n)) }
        }
        return pairs
            .sorted { $0.2 == $1.2 ? $0.0 < $1.0 : $0.2 > $1.2 }
            .prefix(limit)
            .map { ($0.0, $0.1, $0.2) }
    }

    // MARK: - 打断检测

    /// 打断：换人且间隔 < 1.5 秒。返回 (打断者, 被打断者, 时间) 列表
    static func interruptions(segments: [TranscriptSegment],
                              gapThreshold: Double = 1.5)
        -> [(interrupter: String, interrupted: String, time: Double)] {
        var out: [(String, String, Double)] = []
        for i in 1..<segments.count {
            let prev = segments[i - 1]
            let cur = segments[i]
            let pName = prev.speaker ?? ""
            let cName = cur.speaker ?? ""
            guard !pName.isEmpty, !cName.isEmpty, pName != cName else { continue }
            let gap = cur.time - prev.time
            if gap >= 0, gap < gapThreshold {
                out.append((cName, pName, cur.time))
            }
        }
        return out
    }

    // MARK: - 对话时间轴

    /// 一条发言区段（时间轴色带渲染用）
    struct Turn: Equatable, Identifiable {
        let id: Int          // 分段下标
        let speaker: String
        let start: Double
        let duration: Double

        var end: Double { start + duration }
    }

    /// 时间轴区段序列：与分段一一对应，时长与 speakerStats 同口径（turnDuration）
    static func timeline(segments: [TranscriptSegment],
                         totalDuration: Double = 0) -> [Turn] {
        segments.enumerated().compactMap { i, seg in
            let name = seg.speaker ?? ""
            guard !name.isEmpty else { return nil }
            let dur = turnDuration(segments, index: i, totalDuration: totalDuration)
            return Turn(id: i, speaker: name, start: seg.time, duration: max(0.1, dur))
        }
    }

    /// 每位说话人的主色（时间轴着色；稳定哈希保证同名同色跨视图一致）
    static func speakerColor(_ name: String, palette: [String]) -> Int {
        guard !palette.isEmpty else { return 0 }
        var hash = 0
        for u in name.unicodeScalars {
            hash = (hash &* 31 &+ Int(u.value)) & 0xFFFF
        }
        return abs(hash) % palette.count
    }

    // MARK: - 跨录音聚合

    /// 跨录音的说话人汇总
    struct CrossRecordingStat: Equatable, Identifiable {
        let id: String            // 说话人名
        var recordings: Int       // 出现在多少条录音里
        var turns: Int            // 总轮次
        var seconds: Double       // 总发言时长
        var charCount: Int        // 总字数
        var interruptions: Int    // 总打断次数

        var charsPerMinute: Double {
            seconds > 0 ? Double(charCount) / (seconds / 60) : 0
        }
    }

    /// 跨录音按说话人聚合（用于统计页「会议维度」）
    /// - 每条录音内部用 turnDuration 口径，与单条会议视图一致
    static func crossRecordingStats(recordings: [RecordingStore.Recording])
        -> [CrossRecordingStat] {
        var map: [String: CrossRecordingStat] = [:]

        for rec in recordings {
            let segs = rec.segments
            guard !segs.isEmpty else { continue }
            // speakerStats 已按人聚合（每人一条），所以「每人每次命中录音」即 +1 条录音
            let local = speakerStats(segments: segs, totalDuration: rec.duration)
            let intr = interruptionCounts(segments: segs)
            for s in local {
                var item = map[s.id] ?? CrossRecordingStat(id: s.id, recordings: 0,
                                                           turns: 0, seconds: 0,
                                                           charCount: 0, interruptions: 0)
                item.recordings += 1
                item.turns += s.turns
                item.seconds += s.seconds
                item.charCount += s.charCount
                item.interruptions += intr[s.id] ?? 0
                map[s.id] = item
            }
        }
        return map.values.sorted {
            $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds
        }
    }

    /// 每人的打断次数（打断别人）
    static func interruptionCounts(segments: [TranscriptSegment],
                                   gapThreshold: Double = 1.5) -> [String: Int] {
        var counts: [String: Int] = [:]
        for item in interruptions(segments: segments, gapThreshold: gapThreshold) {
            counts[item.interrupter, default: 0] += 1
        }
        return counts
    }
}
