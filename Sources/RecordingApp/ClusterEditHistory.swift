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

        enum Kind: String, Codable, CaseIterable {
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

    /// 存储位置：App Group 文件（跨会话保留）
    private static let fileURL: URL = SharedStorage.file("cluster-edit-history.json")

    /// 存档文件名（按会话区分，用于跨会话合并）
    private static func archiveName(for session: String) -> String {
        "cluster-edit-\(session).json"
    }

    /// 存档目录
    private static var archiveDir: URL {
        SharedStorage.subdirectory("cluster-edits")
    }

    /// 本次会话标识（启动时生成，重启后不同）
    private let sessionID: String = UUID().uuidString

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
        // 同时归档到本会话文件（供下次启动合并）
        archive(edit)
    }

    /// 归档一条编辑到本会话文件
    private func archive(_ edit: Edit) {
        try? FileManager.default.createDirectory(at: Self.archiveDir,
                                                 withIntermediateDirectories: true)
        let url = Self.archiveDir.appendingPathComponent(Self.archiveName(for: sessionID))
        var list: [Edit] = []
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([Edit].self, from: data) {
            list = decoded
        }
        list.append(edit)
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// 合并历史：读取所有会话存档，按 id 去重、按时间排序合并进当前历史。
    ///
    /// App 重启后，之前会话的纠错记录仍在（归档文件里），
    /// 这里把它们合并回来 —— 同一 id 只保留一份（后写的覆盖）。
    func mergeArchived() {
        let dir = Self.archiveDir
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir,
                                                                       includingPropertiesForKeys: nil) else { return }
        var merged: [UUID: Edit] = [:]
        // 先放已有的
        for e in edits { merged[e.id] = e }
        var imported = 0
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let decoded = try? JSONDecoder().decode([Edit].self, from: data) else { continue }
            for e in decoded where merged[e.id] == nil {
                merged[e.id] = e
                imported += 1
            }
        }
        if imported > 0 {
            edits = merged.values.sorted { $0.date < $1.date }
            if edits.count > 30 { edits.removeFirst(edits.count - 30) }
            save()
        }
        pruneArchives(keep: 20)
    }

    /// 清理过旧的会话归档文件
    ///
    /// 每次启动会新建一个归档文件，不清理会无限增长。
    /// 按修改时间保留最近的若干个（更早的内容已合并进主文件）。
    private func pruneArchives(keep: Int) {
        let dir = Self.archiveDir
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir,
                                                                       includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        let sorted = files.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da > db
        }
        for old in sorted.dropFirst(keep) {
            // 不删本会话文件
            if old.lastPathComponent == Self.archiveName(for: sessionID) { continue }
            try? FileManager.default.removeItem(at: old)
        }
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

    // MARK: - 导出 / 导入

    /// 导出的包（可分享给同事导入）
    struct ExportBundle: Codable {
        var version: Int = 1
        var exportedAt: Date = Date()
        var edits: [Edit]
    }

    /// 导出数据
    func exportData() -> Data? {
        try? JSONEncoder().encode(ExportBundle(edits: edits))
    }

    /// 导出到临时文件
    func writeExportFile() throws -> URL {
        guard let data = exportData() else {
            throw NSError(domain: "ClusterEditHistory", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "导出失败")])
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("聚类纠错历史.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 从数据导入（追加到现有历史，id 冲突则跳过）
    @discardableResult
    func importData(_ data: Data) throws -> Int {
        let bundle = try JSONDecoder().decode(ExportBundle.self, from: data)
        guard !bundle.edits.isEmpty else {
            throw NSError(domain: "ClusterEditHistory", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "文件里没有纠错记录")])
        }
        let existing = Set(edits.map(\.id))
        var added = 0
        for e in bundle.edits where !existing.contains(e.id) {
            edits.append(e)
            added += 1
        }
        edits.sort { $0.date < $1.date }
        if edits.count > 30 { edits.removeFirst(edits.count - 30) }
        save()
        return added
    }

    /// 从文件导入
    @discardableResult
    func importFile(_ url: URL) throws -> Int {
        let needsStop = url.startAccessingSecurityScopedResource()
        defer { if needsStop { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try importData(data)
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
        try? data.write(to: Self.fileURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let decoded = try? JSONDecoder().decode([Edit].self, from: data) else {
            // 主文件没有 → 尝试从归档合并
            mergeArchived()
            return
        }
        edits = decoded
        // 再合并其它会话的归档
        mergeArchived()
    }
}
