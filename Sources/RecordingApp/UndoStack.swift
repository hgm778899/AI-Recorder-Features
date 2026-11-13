import Foundation

/// 批量操作的撤销栈。
///
/// 标记批量改组 / 改色 / 删除这类操作一旦执行很难手动恢复，
/// 这里在执行前保存快照，允许一步撤销回操作前状态。
///
/// 跨会话保留：快照以 JSON 落盘到 App Group，App 重启后仍可撤销
/// （只保留标记相关的轻量数据，不含音频）。
@MainActor
final class UndoStack: ObservableObject {
    static let shared = UndoStack()

    /// 一个可撤销的操作
    struct Entry: Identifiable, Codable {
        let id: UUID
        /// 操作描述（「批量归组」等）
        let title: String
        /// 时间戳
        let date: Date
        /// 快照类型
        let kind: Kind
        /// 快照负载
        let payload: Payload
        /// 分组标识（按录音或操作类别分组，便于批量回滚）
        var group: String = ""

        init(id: UUID = UUID(), title: String, date: Date = Date(),
             kind: Kind, payload: Payload, group: String = "") {
            self.id = id
            self.title = title
            self.date = date
            self.kind = kind
            self.payload = payload
            self.group = group
        }

        enum Kind: String, Codable {
            /// 标记集合快照
            case markers
        }

        /// 快照负载
        enum Payload: Codable {
            /// 标记点（所属录音 + 快照列表）
            case markers(recordingID: UUID, items: [MarkerSnapshot])
            /// 说话人改名（逐段快照）
            case speakerRename(RecordingStore.SpeakerRenameSnapshot)

            /// 标记快照
            struct MarkerSnapshot: Codable, Equatable {
                var time: Double
                var name: String
                var group: String
                var colorIndex: Int
            }
        }
    }

    /// 撤销栈
    @Published private(set) var entries: [Entry] = []

    /// 最大保留条数
    private let limit = 20

    /// 落盘位置（App Group，跨 App 共享且重启后保留）
    private static let fileURL: URL = {
        let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.nick.recordingapp")
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("undo-stack.json")
    }()

    private init() {
        load()
    }

    // MARK: - 记录

    /// 记录一个可撤销操作（说话人改名）
    ///
    /// - Parameters:
    ///   - snapshot: 逐段快照（能精确还原，不靠名字反推）
    ///   - group: 分组标识
    func push(title: String, speakerRenames: RecordingStore.SpeakerRenameSnapshot, group: String = "") {
        entries.append(Entry(title: title, kind: .markers,
                              payload: .speakerRename(speakerRenames), group: group))
        trim()
        save()
    }

    /// 记录一个可撤销操作（标记快照）
    ///
    /// - Parameters:
    ///   - title: 操作描述
    ///   - markers: 标记快照
    ///   - group: 分组标识（一般是录音名），用于按分组批量回滚
    func push(title: String,
              markers: [RecordingMarker],
              recordingID: UUID,
              group: String = "") {
        let snapshot = markers.map {
            Entry.Payload.MarkerSnapshot(time: $0.time,
                                         name: $0.name,
                                         group: $0.group,
                                         colorIndex: $0.colorIndex)
        }
        entries.append(Entry(title: title, kind: .markers,
                              payload: .markers(recordingID: recordingID, items: snapshot),
                              group: group))
        trim()
        save()
    }

    /// 记录一个可撤销操作（自定义闭包，仅本次会话有效）
    func push(title: String, undo: @escaping () -> Void) {
        // 闭包无法序列化，只能在内存里保留 —— 存一个空快照占位
        transientUndos.append((title: title, undo: undo))
        trim()
    }

    /// 内存态的闭包撤销（不跨会话）
    private var transientUndos: [(title: String, undo: () -> Void)] = []

    private func trim() {
        if entries.count > limit {
            entries.removeFirst(entries.count - limit)
        }
        if transientUndos.count > limit {
            transientUndos.removeFirst(transientUndos.count - limit)
        }
    }

    /// 撤销最近一次
    @discardableResult
    func pop() -> Entry? {
        // 优先撤销内存态闭包
        if let t = transientUndos.popLast() {
            t.undo()
            return Entry(title: t.title, kind: .markers, payload: .markers(recordingID: UUID(), items: []))
        }
        guard let e = entries.popLast() else { return nil }
        save()
        return e
    }

    /// 取出最近一条的快照（供调用方回写）
    ///
    /// - Returns: (标题, 标记快照, 说话人改名列表) —— 按实际负载填充对应项
    func popSnapshot() -> (title: String, markers: [RecordingMarker], recordingID: UUID?, renames: [RecordingStore.SpeakerRenameSnapshot])? {
        // 内存态闭包优先
        if !transientUndos.isEmpty {
            let t = transientUndos.removeLast()
            t.undo()
            return (t.title, [], nil, [])
        }
        guard let e = entries.popLast() else { return nil }
        save()
        switch e.payload {
        case .markers(let rid, let list):
            let markers = list.map {
                RecordingMarker(time: $0.time, name: $0.name,
                                group: $0.group, colorIndex: $0.colorIndex)
            }
            return (e.title, markers, rid, [])
        case .speakerRename(let snapshot):
            return (e.title, [], nil, [snapshot])
        }
    }

    /// 批量取出指定条目的快照（按时间正序返回）
    ///
    /// - Parameter ids: 要移除的条目 id
    /// - Returns: (标题, 标记快照, 说话人改名列表) 列表，按时间从早到晚
    func popSnapshots(ids: Set<UUID>) -> [(title: String, markers: [RecordingMarker], recordingID: UUID?, renames: [RecordingStore.SpeakerRenameSnapshot])] {
        // 先按时间正序拿到这些条目
        let picked = entries.filter { ids.contains($0.id) }
        // 从栈里移除（并把其余条目保留）
        entries.removeAll { ids.contains($0.id) }
        save()
        return picked.compactMap { e in
            switch e.payload {
            case .markers(let rid, let list):
                let markers = list.map {
                    RecordingMarker(time: $0.time, name: $0.name,
                                    group: $0.group, colorIndex: $0.colorIndex)
                }
                return (e.title, markers, rid, [])
            case .speakerRename(let snapshot):
                return (e.title, [], nil, [snapshot])
            }
        }
    }

    /// 是否可撤销
    var canUndo: Bool { !entries.isEmpty || !transientUndos.isEmpty }

    /// 最近一条的标题
    var lastTitle: String? {
        transientUndos.last?.title ?? entries.last?.title
    }

    /// 清空
    func clear() {
        entries.removeAll()
        transientUndos.removeAll()
        save()
    }

    // MARK: - 持久化

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: Self.fileURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        entries = decoded
    }
}
