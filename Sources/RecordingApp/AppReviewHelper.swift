import StoreKit
import Foundation

/// App 内评分引导：使用 5 次以上 + 录了 3 条 + 距上次 7 天后温和弹窗。
enum AppReviewHelper {
    static func onLaunch() {
        let n = UserDefaults.standard.integer(forKey: "app.launches") + 1
        UserDefaults.standard.set(n, forKey: "app.launches")
    }

    static func maybeRequest(recordingCount: Int) {
        // 开发预览模式不弹评分框
        if DemoData.isDemo { return }
        let launches = UserDefaults.standard.integer(forKey: "app.launches")
        let last = UserDefaults.standard.object(forKey: "app.lastReview") as? Date ?? .distantPast
        guard launches >= 5, recordingCount >= 3,
              Date().timeIntervalSince(last) > 86400 * 7 else { return }

        #if os(iOS)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            SKStoreReviewController.requestReview(in: scene)
            UserDefaults.standard.set(Date(), forKey: "app.lastReview")
        }
        #endif
    }
}