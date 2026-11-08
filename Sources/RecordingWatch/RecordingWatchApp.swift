#if os(watchOS)
import SwiftUI
import WatchConnectivity

/// Apple Watch 伴侣：一键开始/停止 iPhone 录音。
/// 需新建 watchOS target 并把本文件与 WatchConnectivity 能力接线（见 INTEGRATIONS_SETUP.md）。
@main
struct RecordingWatchApp: App {
    var body: some Scene {
        WindowGroup { WatchRecordView() }
    }
}

final class WatchSession: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchSession()
    @Published var reachable = false

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    func send(_ cmd: String) {
        guard WCSession.default.activationState == .activated else { return }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(["command": cmd], replyHandler: nil)
        } else {
            try? WCSession.default.updateApplicationContext(["command": cmd])
        }
    }
    func session(_ s: WCSession, activationDidCompleteWith st: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.reachable = s.isReachable }
    }
    func sessionReachabilityDidChange(_ s: WCSession) {
        DispatchQueue.main.async { self.reachable = s.isReachable }
    }
}

struct WatchRecordView: View {
    @ObservedObject var session = WatchSession.shared
    @State private var recording = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: recording ? "waveform" : "mic.fill")
                .font(.system(size: 30))
                .foregroundStyle(recording ? .red : .pink)
            Button {
                recording.toggle()
                session.send(recording ? "start" : "stop")
            } label: {
                Text(recording ? "停止" : "录音")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .tint(recording ? .red : .pink)
            Text(session.reachable ? "已连接 iPhone" : "未连接")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .onAppear { session.activate() }
    }
}
#endif
