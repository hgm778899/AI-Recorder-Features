import Foundation

/// 聚类纠错历史：记录每一次「合并 / 拆分 / 改名」操作，可逐条回滚。
///
/// 聚类结果常常需要人工纠错（把两个不该合并的人拆开、把两个该合并的人并起来）。
/// 每次纠错都存一份「操作前」的簇快照，回滚时直接还原。
@MainActor
final class ClusterEditHistory: ObservableObject {
    static let shared = ClusterEditHistory()

    /// 一次纠错操作
    struct Edit: Identifiable, Codable, Equatable {
        let id: UUID
        /// 操作类型
        let kind: Kind
        /// 操作描述
        let title: String
        /// 时间
        let date: Date
        /// 操作前的簇快照（回滚用）
        let beforeClusters: [ClusterSnapshot]
        /// 操作后的簇快照
        let afterClusters: [ClusterSnapshot]

        enum Kind: String, Codable {
            case merge, split, rename
        }
    }

    /// 簇快照（只存必要字段，够回滚即可）
    struct ClusterSnapshot: Codable, Equatable, Identifiable {
        var id: UUID
        var name: String
        /// 成员：(录音id, 原说话人名, 时长)
        var members: [Member]

        var id_: UUID { id }

        struct Member: Codable, Equatable {
            var recordingID: UUID
            var rawSpeaker: String
            var duration: Double
        }
    }

    /// 历史记录
    @Published private(set) var edits: [Edit] = []

    /// 存储 key
    private static let key = "clusterEdit.history"

    private init() {
        load()
    }

    /// 记录一次纠错
    func record(kind: Edit.Kind,
                title: String,
                before: [SpeakerClustering.Cluster],
                after: [SpeakerClustering.Cluster]) {
        let edit = Edit(id: UUID(),
                        kind: kind,
                        title: title,
                        date: Date(),
                        beforeClusters: Self.snapshot(before),
                        afterClusters: Self.snapshot(after))
        edits.append(edit)
        if edits.count > 30 { edits.removeFirst(edits.count - 30) }
        save()
    }

    /// 回滚某次操作（返回还原后的簇列表）
    ///
    /// 回滚时会把这笔操作之后的操作也一并撤销（保持状态一致）。
    @discardableResult
    func rollback(_ edit: Edit) -> [SpeakerClustering.Cluster]? {
        guard let idx = edits.firstIndex(where: { $0.id == edit.id }) else { return nil }
        // 连同之后的操作一起回滚
        let snapshots = edit.beforeClusters
        edits.removeSubrange(idx...)
        save()
        return Self.restore(snapshots)
    }

    /// 清空
    func clear() {
        edits.removeAll()
        save()
    }

    /// 是否有历史
    var hasHistory: Bool { !edits.isEmpty }

    // MARK: - 快照转换

    /// 簇 → 快照
    static func snapshot(_ clusters: [SpeakerClustering.Cluster]) -> [ClusterSnapshot] {
        clusters.map { c in
            ClusterSnapshot(id: c.id,
                            name: c.name,
                            members: c.samples.map {
                                .init(recordingID: $0.recordingID,
                                      rawSpeaker: $0.rawSpeaker,
                                      duration: $0.totalDuration)
                            })
        }
    }

    /// 快照 → 簇
    static func restore(_ snapshots: [ClusterSnapshot]) -> [SpeakerClustering.Cluster] {
        snapshots.map { snap in
            let samples = snap.members.map { m in
                SpeakerClustering.Sample(recordingID: m.recordingID,
                                        rawSpeaker: m.rawSpeaker,
                                        totalDuration: m.duration,
                                        feature: [],
                                        isNamed: false)
            }
            return SpeakerClustering.Cluster(name: snap.name,
                                             samples: samples,
                                             centroid: [])
        }
    }

    // MARK: - 持久化

    private func save() {
        guard let data = try? JSONEncoder().encode(edits) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let decoded = try? JSONDecoder().decode([Edit].self, from: data) else { return }
        edits = decoded
    }
}
