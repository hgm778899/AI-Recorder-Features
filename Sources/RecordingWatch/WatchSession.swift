#if os(watchOS)
import Foundation
import WatchConnectivity

/// Watch 与 iPhone 的桥：同步录音文件、接收 iPhone 录音状态、发送遥控指令。
@MainActor
final class WatchSession: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchSession()

    @Published private(set) var reachable = false
    @Published private(set) var activated = false
    @Published private(set) var phoneRecording = false
    @Published private(set) var phoneDuration: TimeInterval = 0
    @Published private(set) var lastError: String?

    private var syncing = Set<UUID>()

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    /// 遥控 iPhone：只在真正可达时发送，避免指令延迟到用户忘记之后才执行
    func send(_ command: String) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            lastError = String(localized: "未连接 iPhone")
            return
        }
        lastError = nil
        session.sendMessage(["command": command], replyHandler: nil) { [weak self] error in
            Task { @MainActor in
                self?.lastError = error.localizedDescription
            }
        }
    }

    // MARK: - 文件同步

    func sync(_ recording: WatchRecording) {
        let session = WCSession.default
        guard session.activationState == .activated,
              !recording.synced,
              !syncing.contains(recording.id) else { return }

        let url = WatchRecordingStore.shared.url(for: recording)
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        syncing.insert(recording.id)
        var metadata: [String: Any] = [
            "id": recording.id.uuidString,
            "title": recording.title,
            "createdAt": recording.createdAt.timeIntervalSince1970,
            "duration": recording.duration
        ]
        if !recording.markerList.isEmpty {
            metadata["markers"] = recording.markerList.map { marker in
                ["time": marker.time, "name": marker.name]
            }
        }
        session.transferFile(url, metadata: metadata)
    }

    func syncPending() {
        for recording in WatchRecordingStore.shared.recordings where !recording.synced {
            sync(recording)
        }
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in
            self.activated = activationState == .activated
            self.reachable = session.isReachable
            if self.activated { self.syncPending() }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.reachable = session.isReachable
            if session.isReachable { self.syncPending() }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.applyState(message) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.applyState(applicationContext) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in self.applyState(userInfo) }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let idString = fileTransfer.file.metadata?["id"] as? String
        Task { @MainActor in
            // 传输结束不等于 iPhone 已入库：等 fileReceived 回执再标记同步
            guard let idString, let id = UUID(uuidString: idString) else { return }
            self.syncing.remove(id)
        }
    }

    private func applyState(_ payload: [String: Any]) {
        if let recording = payload["phoneRecording"] as? Bool {
            phoneRecording = recording
        }
        if let duration = payload["phoneDuration"] as? Double {
            phoneDuration = duration
        }
        if let idString = payload["fileReceived"] as? String,
           let id = UUID(uuidString: idString) {
            WatchRecordingStore.shared.markSynced(id)
        }
    }
}
#endif
