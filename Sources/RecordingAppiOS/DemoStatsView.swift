import SwiftUI

/// 统计页预览（--demo-stats）：注入 30 天真实分布，便于审图和 App Store 截图。
struct DemoStatsView: View {
    @EnvironmentObject private var store: RecordingStore

    var body: some View {
        StatsView()
            .environmentObject(store)
            .onAppear {
                if store.recordings.isEmpty {
                    store.recordings = DemoStatsData.make()
                }
            }
    }
}

private enum DemoStatsData {
    static func make() -> [RecordingStore.Recording] {
        let audio = URL(fileURLWithPath: "/tmp/demo-stats.m4a")
        let tagPool = [
            "产品评审", "产品评审",
            "方言识别", "方言识别", "方言识别",
            "访谈", "周会", "客户沟通", "学习笔记"
        ]
        let titleByTag: [String: String] = [
            "产品评审": "产品评审 · 方言词库",
            "方言识别": "方言词库讨论",
            "访谈": "访谈：黄山话样本",
            "周会": "周会纪要",
            "客户沟通": "客户电话：张伟",
            "学习笔记": "学习笔记：声学特征"
        ]
        let moods = ["积极", "专注", "平静", "待跟进"]
        let speakers = ["说话人1", "说话人2", "说话人3"]
        let paragraph = "今天我们过一下方言词库和转写准确率。黄山话的乡镇口语还要补样本，尤其是休宁、歙县一带的老录音。电流声已经处理，实机上底噪还有一点，下周三给初版。产品这边先把说话人分离的阈值调稳，再做一轮三人会议复测。"

        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func rand() -> Double {
            // SplitMix64：高位分布均匀，日活跃度不会全挤在同一个桶
            seed = seed &+ 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z = z ^ (z >> 31)
            return Double(z >> 11) / Double(1 << 53)
        }

        var items: [RecordingStore.Recording] = []
        let cal = Calendar.current
        for day in 0..<30 {
            // 真实节奏：有空白日，也有一天 3-4 条的高峰
            let roll = rand()
            let perDay = roll < 0.12 ? 0
                : roll < 0.55 ? 1
                : roll < 0.85 ? 2
                : roll < 0.97 ? 3 : 4
            for slot in 0..<perDay {
                let duration = 360.0 + rand() * 2400.0
                let index = items.count
                let created = cal.date(byAdding: .day, value: -day, to: Date())
                    .map { $0.addingTimeInterval(-Double(2 + slot * 4) * 3600) } ?? Date()
                let hasTranscript = rand() > 0.18
                let tagA = tagPool[index % tagPool.count]
                let maybeB = tagPool[(index * 3 + 2) % tagPool.count]
                let tags = (rand() > 0.62 && maybeB != tagA) ? [tagA, maybeB] : [tagA]
                let segments: [TranscriptSegment] = hasTranscript ? [
                    TranscriptSegment(time: 0, text: "大家好，今天主要过一下进度。", speaker: speakers[index % 3]),
                    TranscriptSegment(time: 18, text: "方言词库还差乡镇口语的样本。", speaker: speakers[(index + 1) % 3]),
                    TranscriptSegment(time: 42, text: "下周三给初版，再一起复测。", speaker: speakers[index % 3])
                ] : []

                items.append(RecordingStore.Recording(
                    id: UUID(),
                    url: audio,
                    title: titleByTag[tagA] ?? "录音 \(index + 1)",
                    createdAt: created,
                    duration: duration,
                    byteSize: Int64(duration) * 13_500,
                    transcript: hasTranscript ? paragraph : nil,
                    markers: index % 5 == 0
                        ? [RecordingMarker(time: 42, name: "词库补充", group: "重点", colorIndex: 0)]
                        : [],
                    pinned: index == 0,
                    segments: segments,
                    mood: moods[index % moods.count],
                    tags: tags,
                    notes: ""
                ))
            }
        }
        return items
    }
}
