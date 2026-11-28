import Foundation
import AVFoundation

/// 跨录音说话人聚类：把不同录音里的「说话人1/说话人2…」按声纹归并成同一个人。
///
/// 单条录音内的说话人分离只能给出「说话人1、说话人2」，不同录音之间编号互不相干。
/// 这里用声学特征（F0 + 频谱质心 + 过零率 + 能量）做层次聚类，
/// 把所有录音里的说话人聚成若干「真实人」，再统一重命名。
///
/// 已注册的声纹（VoiceprintStore 里的姓名）作为「锚点」优先参与聚类，
/// 聚类后对应簇直接用真实姓名。
enum SpeakerClustering {

    /// 一个说话人样本（某条录音里的某个说话人）
    struct Sample: Identifiable, Equatable {
        let id = UUID()
        /// 录音 id
        let recordingID: UUID
        /// 录音内原始说话人名（「说话人1」等）
        let rawSpeaker: String
        /// 该说话人在这条录音里的说话总时长
        let totalDuration: Double
        /// 特征向量
        let feature: [Double]
        /// 是否为已注册声纹（真实姓名）
        let isNamed: Bool
    }

    /// 一个聚类结果（一个人）
    struct Cluster: Identifiable, Equatable {
        let id = UUID()
        /// 统一后的名字（真实姓名或「人物 A」）
        var name: String
        /// 簇内样本
        var samples: [Sample]
        /// 簇的质心
        var centroid: [Double]
        /// 簇内平均距离（越小越紧密）
        var avgDistance: Double = 0

        var sampleCount: Int { samples.count }
        /// 覆盖的录音数
        var recordingCount: Int { Set(samples.map(\.recordingID)).count }
        /// 总时长
        var totalDuration: Double { samples.reduce(0) { $0 + $1.totalDuration } }
    }

    /// 聚类结果：录音 + 原说话人 → 统一名字
    struct Result {
        /// 全部簇
        var clusters: [Cluster] = []
        /// (录音id, 原说话人名) → 统一名
        var mapping: [String: String] = [:]

        static func key(_ recordingID: UUID, _ speaker: String) -> String {
            "\(recordingID.uuidString)|\(speaker)"
        }
    }

    enum ClusterError: LocalizedError {
        case noData
        case failed

        var errorDescription: String? {
            switch self {
            case .noData: return String(localized: "没有可用于聚类的说话人数据")
            case .failed: return String(localized: "声纹聚类失败")
            }
        }
    }

    // MARK: - 采样

    /// 从录音中提取所有说话人的特征样本
    ///
    /// 每条录音的每个说话人取其**说话时长最长**的一段做特征（噪声更少）。
    static func collectSamples(recordings: [RecordingStore.Recording],
                               namedPrints: [String: [Double]] = [:]) -> [Sample] {
        var samples: [Sample] = []

        for rec in recordings {
            // 按说话人聚合分段
            var bySpeaker: [String: [(start: Double, end: Double)]] = [:]
            let segs = rec.segments.sorted { $0.time < $1.time }
            for (i, seg) in segs.enumerated() {
                guard let name = seg.speaker, !name.isEmpty else { continue }
                let end = (i + 1 < segs.count) ? segs[i + 1].time : rec.duration
                guard end > seg.time else { continue }
                bySpeaker[name, default: []].append((seg.time, end))
            }

            for (speaker, ranges) in bySpeaker {
                let total = ranges.reduce(0.0) { $0 + ($1.end - $1.start) }
                guard total > 0 else { continue }

                // 取最长的一段
                let longest = ranges.max { ($0.end - $0.start) < ($1.end - $1.start) }!
                let feature = SpeakerFeatures.extract(url: rec.url,
                                                     start: longest.start,
                                                     end: longest.end)
                guard let f = feature else { continue }

                samples.append(Sample(recordingID: rec.id,
                                      rawSpeaker: speaker,
                                      totalDuration: total,
                                      feature: f,
                                      isNamed: false))
            }
        }

        // 已注册声纹作为锚点样本加入
        for (name, feature) in namedPrints {
            guard !feature.isEmpty else { continue }
            samples.append(Sample(recordingID: UUID(),   // 占位 id，不参与录音映射
                                  rawSpeaker: name,
                                  totalDuration: 0,
                                  feature: feature,
                                  isNamed: true))
        }

        return samples
    }

    // MARK: - 聚类

    /// 层次聚类（单遍凝聚法）
    ///
    /// 1. 每个样本自成一簇
    /// 2. 反复找距离最近的两簇，低于阈值就合并
    /// 3. 直到没有可合并的簇
    ///
    /// - Parameters:
    ///   - samples: 样本
    ///   - threshold: 合并阈值（越小越严格）
    static func cluster(samples: [Sample], threshold: Double = 0.28) -> [Cluster] {
        guard !samples.isEmpty else { return [] }

        // 初始簇
        var clusters: [Cluster] = samples.map { s in
            Cluster(name: "", samples: [s], centroid: normalize(s.feature))
        }

        // 单遍凝聚
        var merged = true
        while merged && clusters.count > 1 {
            merged = false
            var bestI = -1, bestJ = -1
            var bestD = Double.greatestFiniteMagnitude

            for i in 0..<(clusters.count - 1) {
                for j in (i + 1)..<clusters.count {
                    let d = distance(clusters[i].centroid, clusters[j].centroid)
                    if d < bestD { bestD = d; bestI = i; bestJ = j }
                }
            }

            if bestI >= 0, bestD < threshold {
                let a = clusters[bestI], b = clusters[bestJ]
                let all = a.samples + b.samples
                let centroid = centroid(of: all)
                let avgD = all.isEmpty ? 0 : all.reduce(0.0) { sum, s in
                    sum + distance(centroid, normalize(s.feature))
                } / Double(all.count)

                let mergedCluster = Cluster(name: "",
                                            samples: all,
                                            centroid: centroid,
                                            avgDistance: avgD)
                // 替换两个簇（保持顺序：合并后的簇放到靠前位置）
                let keep = bestJ
                clusters[keep] = mergedCluster
                clusters.remove(at: bestI)
                merged = true
            }
        }

        // 命名：含已注册姓名的簇用该姓名；否则按说话总时长从多到少给「人物 A/B/…」
        var named: [Int: String] = [:]
        for (i, c) in clusters.enumerated() {
            if let namedSample = c.samples.first(where: { $0.isNamed }) {
                named[i] = namedSample.rawSpeaker
            }
        }
        // 按总时长降序编号
        let order = clusters.indices.sorted { clusters[$0].totalDuration > clusters[$1].totalDuration }
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var letterIdx = 0
        var result: [Cluster] = []
        for idx in order {
            var c = clusters[idx]
            if let n = named[idx] {
                c.name = n
            } else {
                let ch = letters[letterIdx % letters.count]
                letterIdx += 1
                c.name = String(localized: "人物 \(String(ch))")
            }
            result.append(c)
        }
        return result
    }

    /// 合并两个簇（手动纠错：聚错了，把两个人并成一个）
    /// - Parameters:
    ///   - intoIndex: 主簇索引（合并到这个簇）
    ///   - fromIndex: 被合并的簇索引
    /// - Returns: 合并后的簇名
    @discardableResult
    static func merge(clusters: [Cluster], intoIndex: Int, fromIndex: Int) -> String {
        guard clusters.indices.contains(intoIndex), clusters.indices.contains(fromIndex),
              intoIndex != fromIndex else { return "" }
        var newClusters = clusters
        let target = newClusters[intoIndex]
        let source = newClusters[fromIndex]
        var merged = target
        merged.samples = target.samples + source.samples
        merged.centroid = centroid(of: merged.samples)
        merged.avgDistance = merged.samples.isEmpty ? 0 : merged.samples.reduce(0.0) { sum, s in
            sum + distance(merged.centroid, normalize(s.feature))
        } / Double(merged.samples.count)
        newClusters[intoIndex] = merged
        newClusters.remove(at: fromIndex)
        return merged.name
    }

    /// 拆分簇：把某个说话人从簇里分离出来（聚错了，把一个人拆成两个）
    ///
    /// - Parameters:
    ///   - clusters: 簇列表
    ///   - clusterIndex: 所在簇
    ///   - sampleID: 要拆出的样本 id
    ///   - newName: 新簇的名字（空则自动命名）
    /// - Returns: (更新后的簇列表, 新簇名)
    static func split(clusters: [Cluster],
                      clusterIndex: Int,
                      sampleID: UUID,
                      newName: String = "") -> ([Cluster], String) {
        guard clusters.indices.contains(clusterIndex),
              let sample = clusters[clusterIndex].samples.first(where: { $0.id == sampleID }) else {
            return (clusters, "")
        }
        var newClusters = clusters
        // 从原簇移除
        var remaining = newClusters[clusterIndex].samples
        remaining.removeAll { $0.id == sampleID }
        var updated = newClusters[clusterIndex]
        updated.samples = remaining
        updated.centroid = centroid(of: remaining)
        newClusters[clusterIndex] = updated

        // 新建簇
        let name = newName.isEmpty ? nextName(used: newClusters.map(\.name)) : newName
        let newCluster = Cluster(name: name, samples: [sample], centroid: normalize(sample.feature))
        newClusters.append(newCluster)
        return (newClusters, name)
    }

    /// 完整流程：采样 → 聚类 → 生成映射
    static func analyze(recordings: [RecordingStore.Recording],
                        namedPrints: [String: [Double]] = [:],
                        threshold: Double = 0.28) throws -> Result {
        let samples = collectSamples(recordings: recordings, namedPrints: namedPrints)
        guard !samples.isEmpty else { throw ClusterError.noData }

        let clusters = cluster(samples: samples, threshold: threshold)
        var mapping: [String: String] = [:]
        for c in clusters {
            for s in c.samples where !s.isNamed {
                mapping[Result.key(s.recordingID, s.rawSpeaker)] = c.name
            }
        }
        return Result(clusters: clusters, mapping: mapping)
    }

    // MARK: - 增量更新

    /// 增量聚类结果
    struct IncrementalResult {
        /// 更新后的完整状态
        var state: ClusterState
        /// 本次新增的说话人（录音id, 原名, 归到的簇名）
        var newAssignments: [(recordingID: UUID, speaker: String, clusterName: String)] = []
        /// 本次新建的簇
        var newClusterNames: [String] = []
        /// 本次处理的录音数
        var processedCount: Int = 0
        /// 是否有变化
        var hasChanges: Bool { !newAssignments.isEmpty }
    }

    /// 增量聚类：只处理「还没分配过」的说话人。
    ///
    /// 老说话人沿用已有簇；新说话人的特征与已有簇质心比对，
    /// 距离小于阈值就并入该簇，否则新建簇。
    ///
    /// - Parameters:
    ///   - recordings: 全部录音
    ///   - state: 已有状态（nil = 首次，全量聚类）
    ///   - namedPrints: 已注册声纹（真实姓名），作为命名锚点
    ///   - threshold: 合并阈值
    static func updateIncrementally(recordings: [RecordingStore.Recording],
                                    state: ClusterState?,
                                    namedPrints: [String: [Double]] = [:],
                                    threshold: Double = 0.28) throws -> IncrementalResult {
        var st = state ?? ClusterState()
        st.threshold = threshold

        // 采样
        let samples = collectSamples(recordings: recordings, namedPrints: namedPrints)
        guard !samples.isEmpty else { throw ClusterError.noData }

        // 已注册的声纹锚点：用于给簇命名（不作为新说话人）
        let namedSamples = samples.filter(\.isNamed)

        // 找出还没分配的说话人
        var pending: [Sample] = []
        for s in samples where !s.isNamed {
            if st.cluster(of: s.recordingID, speaker: s.rawSpeaker) == nil {
                pending.append(s)
            }
        }

        // 新建的簇从「已注册声纹」起步
        for ns in namedSamples {
            if st.clusters.contains(where: { $0.isNamed && $0.name == ns.rawSpeaker }) { continue }
            let centroid = normalize(ns.feature)
            st.clusters.append(ClusterState.PersistedCluster(name: ns.rawSpeaker,
                                                             centroid: centroid,
                                                             members: [],
                                                             totalDuration: 0,
                                                             isNamed: true))
        }

        var newAssignments: [(UUID, String, String)] = []
        var newClusterNames: [String] = []
        var newClusterIndices: [Int] = []

        // 逐个新说话人归簇
        for s in pending {
            let feat = normalize(s.feature)
            // 找最近的已有簇
            var bestIdx: Int? = nil
            var bestD = Double.greatestFiniteMagnitude
            for (i, c) in st.clusters.enumerated() {
                let d = distance(feat, c.centroid)
                if d < bestD { bestD = d; bestIdx = i }
            }

            if let bi = bestIdx, bestD < threshold {
                // 并入已有簇
                st.clusters[bi].members.append(
                    ClusterState.PersistedCluster.Member(recordingID: s.recordingID,
                                                        rawSpeaker: s.rawSpeaker,
                                                        duration: s.totalDuration))
                st.clusters[bi].totalDuration += s.totalDuration
                // 质心更新（增量平均）。命名锚点簇的成员不含锚点本身，
                // 需把锚点计入样本数，否则首次并入时锚点特征会被整系数丢弃。
                let n = Double(st.clusters[bi].members.count + (st.clusters[bi].isNamed ? 1 : 0))
                let old = st.clusters[bi].centroid
                st.clusters[bi].centroid = zip(old, feat).map { (o, f) in (o * (n - 1) + f) / n }
                newAssignments.append((s.recordingID, s.rawSpeaker, st.clusters[bi].name))
            } else {
                // 新建簇
                let name = nextName(used: st.clusters.map(\.name))
                st.clusters.append(ClusterState.PersistedCluster(name: name,
                                                                 centroid: feat,
                                                                 members: [
                                                                    ClusterState.PersistedCluster.Member(
                                                                        recordingID: s.recordingID,
                                                                        rawSpeaker: s.rawSpeaker,
                                                                        duration: s.totalDuration)
                                                                 ],
                                                                 totalDuration: s.totalDuration,
                                                                 isNamed: false))
                newClusterIndices.append(st.clusters.count - 1)
                newAssignments.append((s.recordingID, s.rawSpeaker, name))
            }
        }

        // 记录已处理的录音
        var processed = Set(st.processedRecordings)
        var processedCount = 0
        for r in recordings where !processed.contains(r.id) {
            processed.insert(r.id)
            processedCount += 1
        }
        st.processedRecordings = Array(processed)
        st.updatedAt = Date()

        // 重排编号（人物 A/B 按总时长），已命名簇的名字不变
        renumber(&st)

        // renumber 会重命名未命名簇，用最终名字同步 newAssignments 与 newClusterNames，
        // 避免返回给 UI 的簇名与最终状态不一致。
        for i in 0..<newAssignments.count {
            let (recID, speaker, _) = newAssignments[i]
            if let c = st.clusters.first(where: { cluster in
                cluster.members.contains { m in m.recordingID == recID && m.rawSpeaker == speaker }
            }) {
                newAssignments[i].2 = c.name
            }
        }
        newClusterNames = newClusterIndices.map { st.clusters[$0].name }

        return IncrementalResult(state: st,
                                 newAssignments: newAssignments,
                                 newClusterNames: newClusterNames,
                                 processedCount: processedCount)
    }

    /// 生成下一个可用名（人物 C / 人物 D …，跳过已用）
    private static func nextName(used: [String]) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for ch in letters {
            let candidate = String(localized: "人物 \(String(ch))")
            if !used.contains(candidate) { return candidate }
        }
        // 超过 26 个时用数字后缀
        var i = 1
        while true {
            let candidate = String(localized: "人物 \(i)")
            if !used.contains(candidate) { return candidate }
            i += 1
        }
    }

    /// 重新编号：未命名簇按总时长降序分配人物 A/B/C…
    private static func renumber(_ st: inout ClusterState) {
        let unnamed = st.clusters.indices.filter { !st.clusters[$0].isNamed }
        let ordered = unnamed.sorted { st.clusters[$0].totalDuration > st.clusters[$1].totalDuration }
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var idx = 0
        for i in ordered {
            let ch = letters[idx % letters.count]
            idx += 1
            st.clusters[i].name = String(localized: "人物 \(String(ch))")
        }
    }

    /// 从状态还原成 UI 用的 Cluster 列表
    static func clusters(from state: ClusterState) -> [Cluster] {
        state.clusters.map { c in
            let samples = c.members.map { m in
                Sample(recordingID: m.recordingID,
                       rawSpeaker: m.rawSpeaker,
                       totalDuration: m.duration,
                       feature: [],
                       isNamed: false)
            }
            return Cluster(name: c.name,
                           samples: samples,
                           centroid: c.centroid,
                           avgDistance: 0)
        }
        .sorted { $0.totalDuration > $1.totalDuration }
    }

    /// 声纹校验结果：两个说话人是不是同一个人
    struct VoiceprintVerdict {
        /// 两个说话人名
        let nameA: String
        let nameB: String
        /// 声纹距离（越小越像；nil = 提取失败）
        let distance: Double?
        /// 是否判定为同一人
        let isSamePerson: Bool
        /// 命中的已注册姓名锚点（用真实姓名反查确认）
        let anchorName: String?
        /// 说明文字
        var reason: String {
            guard let d = distance else {
                if let a = anchorName {
                    return String(localized: "与「\(a)」的声纹一致")
                }
                return String(localized: "无法提取声纹（音频不可用）")
            }
            if let a = anchorName {
                return String(localized: "声纹接近（距离 \(String(format: "%.2f", d))，与「\(a)」一致）")
            }
            if isSamePerson {
                return String(localized: "声纹接近（距离 \(String(format: "%.2f", d))）")
            }
            return String(localized: "声纹不同（距离 \(String(format: "%.2f", d))）")
        }
    }

    /// 提取某条录音里某个说话人的声纹特征（取其说话最长的片段）
    ///
    /// - Returns: 归一化后的特征向量
    static func feature(ofSpeaker speaker: String,
                        in recording: RecordingStore.Recording) -> [Double]? {
        let segs = recording.segments.sorted { $0.time < $1.time }
        var ranges: [(Double, Double)] = []
        for (i, seg) in segs.enumerated() {
            guard seg.speaker == speaker else { continue }
            let end = (i + 1 < segs.count) ? segs[i + 1].time : recording.duration
            guard end > seg.time else { continue }
            ranges.append((seg.time, end))
        }
        guard let longest = ranges.max(by: { ($0.1 - $0.0) < ($1.1 - $1.0) }) else { return nil }
        guard let f = SpeakerFeatures.extract(url: recording.url,
                                             start: longest.0,
                                             end: longest.1) else { return nil }
        return normalize(f)
    }

    /// 校验两个说话人名是否可能是同一个人（用声纹距离二次确认）
    ///
    /// - Parameters:
    ///   - nameA / nameB: 两个说话人名
    ///   - recordings: 录音列表
    ///   - threshold: 距离阈值（小于则判为同一人）
    /// - Returns: 校验结果
    static func verifySameSpeaker(nameA: String,
                                  nameB: String,
                                  recordings: [RecordingStore.Recording],
                                  threshold: Double = 0.35,
                                  namedPrints: [String: [Double]] = [:]) -> VoiceprintVerdict {
        // 找出两者都出现过的录音（同一录音里对比最可靠）
        let shared = recordings.filter { rec in
            let speakers = Set(rec.segments.compactMap(\.speaker))
            return speakers.contains(nameA) && speakers.contains(nameB)
        }
        let useRecords = shared.isEmpty ? recordings : shared

        var distances: [Double] = []
        for rec in useRecords {
            let fa = feature(ofSpeaker: nameA, in: rec)
            let fb = feature(ofSpeaker: nameB, in: rec)
            guard let fa, let fb, fa.count == fb.count, !fa.isEmpty else { continue }
            distances.append(distance(fa, fb))
        }

        // 已注册姓名锚点：两者是否都对得上同一个真实姓名
        let anchor = matchAnchor(nameA: nameA, nameB: nameB,
                                 recordings: useRecords,
                                 namedPrints: namedPrints,
                                 threshold: threshold)

        guard !distances.isEmpty else {
            // 提取失败 → 退回「已注册姓名锚点」判断
            return VoiceprintVerdict(nameA: nameA, nameB: nameB,
                                     distance: nil,
                                     isSamePerson: anchor != nil,
                                     anchorName: anchor)
        }
        let avg = distances.reduce(0, +) / Double(distances.count)

        // 若都匹配到同一个已注册姓名 → 强证据，判为同一人
        if let anchor {
            return VoiceprintVerdict(nameA: nameA, nameB: nameB,
                                     distance: avg,
                                     isSamePerson: true,
                                     anchorName: anchor)
        }
        return VoiceprintVerdict(nameA: nameA, nameB: nameB,
                                 distance: avg,
                                 isSamePerson: avg < threshold,
                                 anchorName: nil)
    }

    /// 用已注册的姓名声纹做锚点确认
    ///
    /// 分别算 nameA / nameB 与每个已注册姓名的距离；
    /// 若两者都最接近同一个已注册姓名，说明它们就是这个人。
    ///
    /// - Returns: 命中的姓名（没有则 nil）
    static func matchAnchor(nameA: String,
                            nameB: String,
                            recordings: [RecordingStore.Recording],
                            namedPrints: [String: [Double]],
                            threshold: Double = 0.35) -> String? {
        guard !namedPrints.isEmpty, !recordings.isEmpty else { return nil }

        func closest(_ name: String) -> (String, Double)? {
            for rec in recordings {
                guard let f = feature(ofSpeaker: name, in: rec) else { continue }
                var best: (String, Double)? = nil
                for (registered, vec) in namedPrints {
                    guard vec.count == f.count, !vec.isEmpty else { continue }
                    let d = distance(f, normalize(vec))
                    if best == nil || d < best!.1 { best = (registered, d) }
                }
                if let b = best, b.1 < threshold { return b }
            }
            return nil
        }

        guard let a = closest(nameA), let b = closest(nameB), a.0 == b.0 else { return nil }
        return a.0
    }

    /// 批量校验一组合并计划（逐对比较）
    static func verifyMergePlan(_ group: SpeakerNameMatcher.MergeGroup,
                                 recordings: [RecordingStore.Recording],
                                 threshold: Double = 0.35,
                                 namedPrints: [String: [Double]] = [:]) -> [VoiceprintVerdict] {
        let others = group.names.filter { $0 != group.canonical }
        return others.map {
            verifySameSpeaker(nameA: $0, nameB: group.canonical,
                              recordings: recordings,
                              threshold: threshold,
                              namedPrints: namedPrints)
        }
    }

    /// 合并影响范围
    struct MergeImpact {
        /// 涉及的录音数
        var recordingCount: Int = 0
        /// 涉及的段落数
        var segmentCount: Int = 0
        /// 涉及的录音标题
        var recordings: [String] = []
        /// 其中被改成规范名的原说话人
        var renamedFrom: [String] = []
    }

    /// 计算合并的影响范围
    ///
    /// 用户点「合并」前要能看清：会动几条录音、多少个段落、哪些名字会被改。
    static func mergeImpact(group: SpeakerNameMatcher.MergeGroup,
                             recordings: [RecordingStore.Recording]) -> MergeImpact {
        var impact = MergeImpact()
        var recTitles: [String] = []
        for rec in recordings {
            let affected = rec.segments.filter { s in
                guard let spk = s.speaker else { return false }
                return group.names.contains(spk)
            }
            guard !affected.isEmpty else { continue }
            impact.segmentCount += affected.count
            recTitles.append(rec.title)
            for s in affected {
                if let spk = s.speaker, spk != group.canonical,
                   !impact.renamedFrom.contains(spk) {
                    impact.renamedFrom.append(spk)
                }
            }
        }
        impact.recordingCount = recTitles.count
        impact.recordings = recTitles
        return impact
    }

    /// 合并前提示：说明文字
    static func mergeImpactText(group: SpeakerNameMatcher.MergeGroup,
                                 recordings: [RecordingStore.Recording]) -> String {
        let impact = mergeImpact(group: group, recordings: recordings)
        guard impact.recordingCount > 0 else {
            return String(localized: "没有录音用到这些名字，无需合并")
        }
        let names = impact.renamedFrom.joined(separator: "、")
        return String(localized: "将改动 \(impact.recordingCount) 条录音的 \(impact.segmentCount) 个段落：\(names) → \(group.canonical)")
    }

    // MARK: - 向量工具

    /// 归一化（与 Voiceprint 一致：除以最大绝对值）
    private static func normalize(_ v: [Double]) -> [Double] {
        let m = max(1e-6, v.map { abs($0) }.max() ?? 1)
        return v.map { $0 / m }
    }

    /// 欧氏距离
    private static func distance(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<min(a.count, b.count) {
            let d = a[i] - b[i]
            s += d * d
        }
        return sqrt(s)
    }

    /// 簇质心
    static func centroid(of samples: [Sample]) -> [Double] {
        guard let first = samples.first else { return [] }
        var sum = [Double](repeating: 0, count: first.feature.count)
        for s in samples {
            let f = normalize(s.feature)
            for i in 0..<min(sum.count, f.count) { sum[i] += f[i] }
        }
        let n = Double(samples.count)
        return sum.map { $0 / n }
    }
}
