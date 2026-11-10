import Foundation

/// 开发用演示数据：离屏渲染 / 调试入口共用。
enum DemoData {
    static func recording() -> RecordingStore.Recording {
        RecordingStore.Recording(
            id: UUID(),
            url: URL(fileURLWithPath: "/tmp/demo.m4a"),
            title: "产品评审会议记录",
            createdAt: Date(),
            duration: 312,
            byteSize: 4_200_000,
            transcript: "今天我们讨论三个方向。第一是方言识别，要覆盖黄山话。第二是转写准确率，电流声要彻底解决。第三是本地优先，录音不能上云。",
            markers: [42, 128],
            pinned: true,
            segments: [],
            mood: "积极",
            tags: ["方言识别", "产品评审"],
            notes: "待跟进：黄山话准确率实测"
        )
    }
}
