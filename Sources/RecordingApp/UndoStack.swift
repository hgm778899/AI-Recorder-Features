import Foundation

/// 批量操作的撤销栈。
///
/// 标记批量改组 / 改色 / 删除这类操作一旦执行很难手动恢复，
/// 这里在执行前保存快照，允许一步撤销回操作前状态。
@MainActor
final class UndoStack: ObservableObject {
    static let shared = UndoStack()

    /// 一个可撤销的操作
    struct Entry: Identifiable {
        let id = UUID()
        /// 操作描述（「批量归组」等）
        let title: String
        /// 撤销时执行
        let undo: () -> Void
        /// 时间戳
        let date = Date()
    }

    /// 撤销栈
    @Published private(set) var entries: [Entry] = []

    /// 最大保留条数
    private let limit = 20

    private init() {}

    /// 记录一个可撤销操作
    func push(title: String, undo: @escaping () -> Void) {
        entries.append(Entry(title: title, undo: undo))
        if entries.count > limit {
            entries.removeFirst(entries.count - limit)
        }
    }

    /// 撤销最近一次
    @discardableResult
    func pop() -> Entry? {
        guard let e = entries.last else { return nil }
        entries.removeLast()
        e.undo()
        return e
    }

    /// 是否可撤销
    var canUndo: Bool { !entries.isEmpty }

    /// 最近一条的标题
    var lastTitle: String? { entries.last?.title }

    /// 清空
    func clear() { entries.removeAll() }
}
