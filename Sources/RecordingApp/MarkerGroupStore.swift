import Foundation
import SwiftUI

/// 标记分组管理器：管理全局分组列表（名称 + 颜色）。
///
/// 分组是跨录音共享的（同一套「重点/待办/疑问」语义），
/// 但每个标记点归属哪个分组是记录级数据。
@MainActor
final class MarkerGroupStore: ObservableObject {
    static let shared = MarkerGroupStore()

    private static let key = "settings.markerGroups"

    /// 全部分组（用户可增删改）
    @Published var groups: [MarkerGroup] {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([MarkerGroup].self, from: data),
           !decoded.isEmpty {
            groups = decoded
        } else {
            groups = MarkerGroup.defaults
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(groups) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// 新增分组
    @discardableResult
    func add(name: String, colorIndex: Int) -> MarkerGroup {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let g = MarkerGroup(name: trimmed.isEmpty ? String(localized: "新分组") : trimmed,
                            colorIndex: colorIndex)
        groups.append(g)
        return g
    }

    /// 删除分组（引用该分组的标记会退回「未分组」）
    func remove(_ group: MarkerGroup) {
        groups.removeAll { $0.name == group.name }
    }

    /// 重命名分组
    func rename(_ group: MarkerGroup, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        for i in groups.indices where groups[i].name == group.name {
            groups[i].name = trimmed
        }
    }

    /// 改分组颜色
    func setColor(_ colorIndex: Int, for group: MarkerGroup) {
        for i in groups.indices where groups[i].name == group.name {
            groups[i].colorIndex = colorIndex
        }
    }

    /// 查找分组
    func group(named name: String) -> MarkerGroup? {
        groups.first { $0.name == name }
    }

    /// 某分组的颜色索引（找不到返回 -1）
    func colorIndex(of name: String) -> Int {
        group(named: name)?.colorIndex ?? -1
    }
}
