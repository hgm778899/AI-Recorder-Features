import SwiftUI
import StoreKit

// MARK: - iOS 入口
#if os(iOS)
@main
struct RecordingAppApp: App {
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var store = RecordingStore()
    @StateObject private var systemAudio = SystemAudioRecorder()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(recorder)
                .environmentObject(store)
                .environmentObject(systemAudio)
                .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
                .tint(.pink)
                .onAppear { AppReviewHelper.onLaunch() }
        }
        .onChange(of: store.recordings.count) { _, count in
            if count > 0 { AppReviewHelper.maybeRequest(recordingCount: count) }
        }
    }
}
#endif
