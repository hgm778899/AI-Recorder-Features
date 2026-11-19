#if os(watchOS)
import SwiftUI

@main
struct RecordingWatchApp: App {
    init() {
        WatchSession.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
        }
    }
}

/// 三页：录音 / 最近 / 手机。左右滑动切换。
struct WatchRootView: View {
    var body: some View {
        TabView {
            WatchRecordPage()
            WatchRecentPage()
            WatchPhonePage()
        }
        .tabViewStyle(.page)
        .preferredColorScheme(.dark)
        .background(WatchTheme.page.ignoresSafeArea())
    }
}
#endif
