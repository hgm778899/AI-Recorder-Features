import Foundation

/// 跨进程共享的本地存储位置。
///
/// 优先使用 App Group 容器（主 App / Widget / Watch 共享）；
/// 若当前构建没有 App Group 权限（例如本地 ad-hoc 签名的开发构建），
/// 回退到 Application Support —— **不能回退到临时目录**，
/// 系统会清理临时目录，导致「跨会话保留」失效。
enum SharedStorage {
    static let appGroupID = "group.com.nick.recordingapp"

    /// 数据根目录
    static var directory: URL {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return group
        }
        // 无 App Group：落到 Application Support（持久化，不会被系统清理）
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("RecordingApp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 在共享目录下取一个文件 URL
    static func file(_ name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    /// 在共享目录下取一个子目录（自动创建）
    static func subdirectory(_ name: String) -> URL {
        let dir = directory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
