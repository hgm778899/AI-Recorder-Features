import Foundation

/// 回收站保留策略（纯逻辑，可测）：判定哪些条目过期。
/// ItemMeta / RecordingStore.Recording 由调用方提供形状（meta 层概念，不碰文件系统）。
enum TrashPolicy {
    /// 判定回收站中过期的条目
    /// - trashedAt 优先取 meta 记录；缺失时用 fileDates 兜底（旧版本删除的条目）
    /// - 两者都缺失 → 不过期（保守：宁可多留，不静默删数据）
    static func expiredItems(in trash: [RecordingStore.Recording],
                             meta: [String: ItemMeta],
                             retentionDays: Int,
                             now: Date,
                             fileDates: [String: Date] = [:]) -> [RecordingStore.Recording] {
        guard retentionDays > 0 else { return [] }   // 0 = 永久保留
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86400)
        return trash.filter { item in
            let at = meta[item.baseName]?.trashedAt
                ?? fileDates[item.baseName]
            guard let deletedAt = at else { return false }
            return deletedAt < cutoff
        }
    }

    /// 剩余保留天数（向上取整；0 = 今天清理；nil = 永久保留或无删除时间）
    static func remainingDays(trashedAt: Date?, retentionDays: Int, now: Date = Date()) -> Int? {
        guard retentionDays > 0, let at = trashedAt else { return nil }
        let elapsed = now.timeIntervalSince(at)
        let remain = Double(retentionDays) - elapsed / 86400
        return max(0, Int(remain.rounded(.up)))
    }
}

/// 文件改名时的元数据迁移（纯逻辑，可测）。
/// `uniqueDestination` 遇到同名冲突会加 `-2` 后缀；meta 以 base 名为 key，
/// 迁移必须「复制到新 key + 删除旧 key」，否则旧 key 变孤儿、新 key 失联。
enum MetadataMigration {
    /// 计算迁移后的 meta 字典
    /// - Parameters:
    ///   - meta: 原字典
    ///   - oldBase: 原 base 名（回收站/录音库里的文件名主体）
    ///   - newBase: 改名后的 base
    ///   - transform: 对迁移后的条目做修改（如清 trashedAt、写删除时间）
    /// - Returns: 迁移后的字典
    static func migrate(meta: [String: ItemMeta],
                        from oldBase: String,
                        to newBase: String,
                        transform: (inout ItemMeta) -> Void) -> [String: ItemMeta] {
        var copy = meta
        var item = copy[oldBase] ?? ItemMeta()
        transform(&item)
        if newBase != oldBase {
            copy.removeValue(forKey: oldBase)
        }
        copy[newBase] = item
        return copy
    }
}

/// 解析「当前库内真实 base 名」（纯逻辑，可测）。
/// UI 持有的 `Recording` 是快照；改名前捕获的旧快照 baseName 已过时，
/// 用它当 meta key 会把元数据写到孤儿 key 上。
enum LiveBaseResolver {
    static func resolve(id: UUID,
                        in recordings: [RecordingStore.Recording]) -> String? {
        recordings.first { $0.id == id }?.baseName
    }

    /// 兜底：库内找不到时用快照值（录音可能刚被删除）
    static func resolve(id: UUID,
                        in recordings: [RecordingStore.Recording],
                        fallback: String) -> String {
        resolve(id: id, in: recordings) ?? fallback
    }
}
