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
                .foregroundStyle(recording ? .red : ThemeAccent.accent)
            Button {
                recording.toggle()
                session.send(recording ? "start" : "stop")
            } label: {
                Text(recording ? "停止" : "录音")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .tint(recording ? .red : ThemeAccent.accent)
            Text(session.reachable ? "已连接 iPhone" : "未连接")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .onAppear { session.activate() }
    }
}
#endif

/// 轻量主题色读取：与主 App 的 Theme 使用同一个 UserDefaults key，
/// Watch 端不依赖主 App 的 Theme 类型，避免跨 target 引用。
enum ThemeAccent {
    private static let key = "settings.themeAccent"
    /// 与主 App / Widget 共享的 App Group，用于跨进程读取主题色
    private static let suite = "group.com.nick.recordingapp"

    static var accent: Color {
        let name = UserDefaults(suiteName: suite)?.string(forKey: key)
            ?? UserDefaults.standard.string(forKey: key)
            ?? "pink"
        switch name {
        case "rose":     return Color(red: 0.96, green: 0.44, blue: 0.58)
        case "peach":    return Color(red: 1.00, green: 0.64, blue: 0.54)
        case "sunset":   return Color(red: 1.00, green: 0.46, blue: 0.30)
        case "lemon":    return Color(red: 0.93, green: 0.85, blue: 0.28)
        case "mint":     return Color(red: 0.30, green: 0.86, blue: 0.70)
        case "teal":     return Color(red: 0.12, green: 0.76, blue: 0.72)
        case "azure":    return Color(red: 0.20, green: 0.62, blue: 0.96)
        case "indigo":   return Color(red: 0.38, green: 0.36, blue: 0.92)
        case "lavender": return Color(red: 0.70, green: 0.56, blue: 0.99)
        case "slate":    return Color(red: 0.40, green: 0.51, blue: 0.76)
        default:         return Color(red: 1.0, green: 0.34, blue: 0.60)
        }
    }
}
