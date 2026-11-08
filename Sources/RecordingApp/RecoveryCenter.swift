import Foundation

/// 录音中断恢复：录音期间写一个「进行中」标记，
/// 正常结束会删除；若启动时发现标记还在，说明上次异常退出。
enum RecoveryCenter {
    struct Pending {
        let url: URL
        let startedAt: Date?
    }

    private static var markerURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("RecordingApp/inflight.json")
    }

    static func begin(path: URL) {
        let payload: [String: Any] = [
            "path": path.path,
            "startedAt": Date().timeIntervalSince1970
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        try? FileManager.default.createDirectory(at: markerURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: markerURL, options: .atomic)
    }

    static func finish() {
        try? FileManager.default.removeItem(at: markerURL)
    }

    /// 启动时检查是否有未完成的录音
    static func pending() -> Pending? {
        guard let data = try? Data(contentsOf: markerURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = obj["path"] as? String else { return nil }

        let url = URL(fileURLWithPath: path)
        // 文件不存在或太小（只有文件头）就认为没东西可救
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard FileManager.default.fileExists(atPath: url.path), size > 8192 else {
            finish()
            return nil
        }

        let started = (obj["startedAt"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) }
        return Pending(url: url, startedAt: started)
    }

    /// 把恢复出来的文件交给存储层
    static func discardMarker() {
        finish()
    }
}
