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
                store.recordings.insert(demo, at: 0)

                // 再补几条，便于验证跨录音全局搜索
                var d2 = DemoData.recording()
                d2.pinned = false
                d2.title = "方言词库讨论"
                d2.createdAt = Date().addingTimeInterval(-86_400)
                d2.duration = 188
                d2.byteSize = 2_600_000
                d2.mood = "专注"
                d2.tags = ["方言识别"]
                d2.url = demo.url
                d2.transcript = "这次专门讨论黄山话的词库，要覆盖到乡镇口语。"
                d2.segments = [
                    TranscriptSegment(time: 0, text: "这次专门讨论黄山话的词库。", speaker: "说话人1"),
                    TranscriptSegment(time: 4, text: "乡镇口语也要覆盖到。", speaker: "说话人2")
                ]
                var d3 = DemoData.recording()
                d3.pinned = false
                d3.title = "转写准确率复盘"
                d3.createdAt = Date().addingTimeInterval(-2 * 86_400)
                d3.duration = 421
                d3.byteSize = 6_100_000
                d3.mood = "平静"
                d3.tags = ["产品评审"]
                d3.url = demo.url
                d3.transcript = "电流声问题已经解决，方言准确率还需要实测。"
                d3.segments = [
                    TranscriptSegment(time: 0, text: "电流声问题已经解决。", speaker: "说话人1"),
                    TranscriptSegment(time: 3, text: "方言准确率还需要实测。", speaker: "说话人3")
                ]
                var d4 = DemoData.recording()
                d4.pinned = false
                d4.title = "方言词库评审"
                d4.createdAt = Date().addingTimeInterval(-3 * 86_400)
                d4.duration = 267
                d4.byteSize = 3_900_000
                d4.mood = "积极"
                d4.tags = ["方言识别", "产品评审"]
                d4.url = demo.url
                d4.transcript = "方言词库要补充乡镇口语，还要加黄山话老录音样本。"
                d4.segments = [
                    TranscriptSegment(time: 0, text: "方言词库要补充乡镇口语。", speaker: "说话人2"),
                    TranscriptSegment(time: 120, text: "还要加黄山话老录音样本。", speaker: "说话人1"),
                    TranscriptSegment(time: 210, text: "方言的准确率得实测。", speaker: "说话人3")
                ]
                // 相近名字的说话人（验证模糊匹配）
                d4.segments.append(TranscriptSegment(time: 240, text: "老张补充了一条词。", speaker: "老张"))
                d4.segments.append(TranscriptSegment(time: 250, text: "张3 那边还有样本。", speaker: "张3"))
                d4.segments.append(TranscriptSegment(time: 260, text: "张三确认了下周排期。", speaker: "张三"))
                store.recordings.append(d2)
                store.recordings.append(d3)
                store.recordings.append(d4)
            }
            // 预填全局搜索词
            if CommandLine.arguments.contains("--demo-global") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    NotificationCenter.default.post(name: .demoGlobalSearch, object: "方言")
                }
            }
        }
    }
}

