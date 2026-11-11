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
            segments: [
                TranscriptSegment(time: 0, text: "今天我们讨论三个方向。", speaker: "说话人1"),
                TranscriptSegment(time: 6.5, text: "第一是方言识别，要覆盖黄山话，词库还得补。", speaker: "说话人2"),
                TranscriptSegment(time: 18.2, text: "黄山话这边我这边能提供样本，祖上传下来的老录音也有。", speaker: "说话人1"),
                TranscriptSegment(time: 32.0, text: "第二是转写准确率，电流声要彻底解决。", speaker: "说话人2"),
                TranscriptSegment(time: 46.8, text: "高通的滤波器已经加上了，实机再验一下底噪。", speaker: "说话人3"),
                TranscriptSegment(time: 62.4, text: "第三是本地优先，录音不能上云，这个是硬要求。", speaker: "说话人1"),
                TranscriptSegment(time: 80.1, text: "同意，转写可以走本地模型，云端只做可选增强。", speaker: "说话人2"),
                TranscriptSegment(time: 96.5, text: "那就按这个方向排期，下周三给初版。", speaker: "说话人1")
            ],
            mood: "积极",
            tags: ["方言识别", "产品评审"],
            notes: "待跟进：黄山话准确率实测"
        )
    }
}
