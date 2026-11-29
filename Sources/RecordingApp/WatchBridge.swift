#if os(iOS)
import Foundation
import WatchConnectivity
import SwiftUI

struct WatchFileMarker: Codable, Hashable {
    var time: Double
    var name: String
}

/// 手表同步到 iPhone 的元数据（与音频文件同名的 .json sidecar）
struct WatchFileMeta: Codable {
    var title: String
    var createdAt: Date
    var duration: Double
    var markers: [WatchFileMarker]?
}

/// iPhone 侧 Watch 桥接：接收手表的「开始/停止」指令、录音文件，并把 iPhone 录音状态回传。
final class WatchBridge: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchBridge()
    @Published var isReachable = false

    private var lastState: [String: Any] = [:]
    /// lastState 的锁：updatePhoneState 从主线程调用，
    /// activationDidCompleteWith 在 WCSession 私有队列回调，需互斥
    private let stateLock = NSLock()

    /// Watch 录音先落到这里，再由主 App 导入录音库；App 没在前台时也不会丢
    static var inboxDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("WatchInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// 把 iPhone 当前录音状态发给手表，用于遥控页显示
    func updatePhoneState(isRecording: Bool, duration: TimeInterval) {
        stateLock.lock()
        lastState = [
            "phoneRecording": isRecording,
            "phoneDuration": duration
        ]
        let snapshot = lastState
        stateLock.unlock()
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(snapshot, replyHandler: nil)
        } else {
            try? session.updateApplicationContext(snapshot)
        }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession,
                 activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        DispatchQueue.main.async { self.isReachable = session.isReachable }
        stateLock.lock()
        let snapshot = lastState
        let hasState = !lastState.isEmpty
        stateLock.unlock()
        if activationState == .activated, hasState {
            if session.isReachable {
                session.sendMessage(snapshot, replyHandler: nil)
            } else {
                try? session.updateApplicationContext(snapshot)
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let cmd = message["command"] as? String else { return }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .watchRecordingCommand, object: cmd)
        }
    }

    /// Watch 录音文件：复制到 WatchInbox，写 sidecar，主 App 在前台时立即导入
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let metadata = file.metadata ?? [:]
        let id = metadata["id"] as? String ?? UUID().uuidString
        let ext = file.fileURL.pathExtension.isEmpty ? "m4a" : file.fileURL.pathExtension
        let dest = Self.inboxDirectory.appendingPathComponent("\(id).\(ext)")

        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: file.fileURL, to: dest)
        } catch {
            return
        }

        let rawMarkers = metadata["markers"] as? [[String: Any]] ?? []
        let markers = rawMarkers.compactMap { item -> WatchFileMarker? in
            guard let time = item["time"] as? Double else { return nil }
            return WatchFileMarker(time: time,
                                   name: item["name"] as? String ?? String(localized: "标记"))
        }
        let meta = WatchFileMeta(
            title: metadata["title"] as? String ?? String(localized: "手表录音"),
            createdAt: Date(timeIntervalSince1970: metadata["createdAt"] as? Double ?? Date().timeIntervalSince1970),
            duration: metadata["duration"] as? Double ?? 0,
            markers: markers.isEmpty ? nil : markers
        )
        if let data = try? JSONEncoder().encode(meta) {
            try? data.write(to: dest.deletingPathExtension().appendingPathExtension("json"),
                            options: .atomic)
        }

        // 回执给手表：文件已经落到 iPhone 的 WatchInbox，手表可以标记已同步
        let ack: [String: Any] = ["fileReceived": id]
        if WCSession.default.activationState == .activated {
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(ack, replyHandler: nil)
            } else {
                WCSession.default.transferUserInfo(ack)
            }
        }

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .watchRecordingReceived, object: dest)
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.isReachable = session.isReachable }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}

extension Notification.Name {
    /// 收到手表录音文件（object 为 WatchInbox 中的 URL）
    static let watchRecordingReceived = Notification.Name("watch.recordingReceived")
}
#endif
