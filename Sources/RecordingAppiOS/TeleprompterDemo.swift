import SwiftUI

/// 提词镜 UI 预览（仅开发用：--demo-teleprompter）
struct TeleprompterDemo: View {
    @StateObject private var live = DemoLiveTranscriber()

    var body: some View {
        TeleprompterView(liveTranscriber: live)
    }
}

/// 假字幕源：用于验证提词镜排版（--demo-teleprompter）
final class DemoLiveTranscriber: ObservableObject, TeleprompterSource {
    @Published var isActive = true
    @Published var finalText = "各位好，今天我们讨论一下录音 App 的新功能迭代计划。首先是说话人分离的准确率提升，需要在特征提取里加入更多维度，比如基频变化率和共振峰。"
    @Published var partialText = "第二项是方言专业词库的"
}

/// 列表页预览（--demo-list）：注入带说话人的假录音，验证说话人筛选条
struct DemoListView: View {
    @EnvironmentObject private var store: RecordingStore

    var body: some View {
        ZStack {
            AuroraBackground()
            RecordingsListView()
                .environmentObject(store)
        }
        .onAppear {
            if store.recordings.isEmpty {
                var demo = DemoData.recording()
                demo.title = "产品评审会议记录"
                demo.url = URL(fileURLWithPath: "/tmp/demo.m4a")
                store.recordings.insert(demo, at: 0)
            }
        }
    }
}
