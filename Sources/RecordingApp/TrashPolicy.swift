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
