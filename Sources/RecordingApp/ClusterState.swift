import Foundation

/// 声纹聚类的持久化状态：让新增录音只需聚类「新说话人」，
/// 老的说话人沿用之前的归属，不必全量重算。
struct ClusterState: Codable, Equatable {
    /// 版本号（结构变化时递增）
    var version: Int = 1
    /// 已聚类的簇（质心 + 名字 + 成员映射）
    var clusters: [PersistedCluster] = []
    /// 已处理的录音 id（避免重复采样）
    var processedRecordings: [UUID] = []
    /// 阈值（聚类时用的）
    var threshold: Double = 0.28
    /// 最后更新时间
    var updatedAt: Date = Date()

    /// 一个持久化的簇
    struct PersistedCluster: Codable, Equatable, Identifiable {
        var id: UUID = UUID()
        /// 统一名（「人物 A」或真实姓名）
        var name: String
        /// 簇质心（归一化后的平均特征）
        var centroid: [Double]
        /// 成员：(录音id, 原说话人名) → 该簇
        var members: [Member] = []
        /// 总说话时长（用于编号排序）
        var totalDuration: Double = 0
        /// 是否由已注册声纹命名
        var isNamed: Bool = false

        /// 成员
        struct Member: Codable, Equatable {
            var recordingID: UUID
            var rawSpeaker: String
            var duration: Double
        }
    }

    /// 存储 key
    private static let key = "speakerCluster.state"

    /// 读取
    static func load() -> ClusterState {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(ClusterState.self, from: data) else {
            return ClusterState()
        }
        return s
    }

    /// 保存
    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    /// 清空
    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// 成员 key
    static func memberKey(recordingID: UUID, speaker: String) -> String {
        "\(recordingID.uuidString)|\(speaker)"
    }

    /// 查找某个说话人所属的簇
    func cluster(of recordingID: UUID, speaker: String) -> PersistedCluster? {
        let key = Self.memberKey(recordingID: recordingID, speaker: speaker)
        return clusters.first { c in c.members.contains { Self.memberKey(recordingID: $0.recordingID, speaker: $0.rawSpeaker) == key } }
    }

    /// 全部已分配说话人
    var assignedCount: Int { clusters.reduce(0) { $0 + $1.members.count } }
}
