import Foundation
import AVFoundation

/// 开发用演示数据：离屏渲染 / 调试入口共用。
enum DemoData {
    /// 是否处于任一开发预览模式（--demo-*），用于跳过权限请求等。
    static var isDemo: Bool {
        let args = CommandLine.arguments
        // --tab 也是开发预览参数（直接进入某个分类）
        return args.contains { $0.hasPrefix("--demo-") } || args.contains("--tab")
    }

    static func recording() -> RecordingStore.Recording {
        let segments: [TranscriptSegment] = [
            TranscriptSegment(time: 0, text: "大家好，我是张伟，负责这块。", speaker: "说话人1"),
            TranscriptSegment(time: 3.0, text: "今天我们讨论三个方向。", speaker: "说话人1"),
            TranscriptSegment(time: 6.5, text: "第一是方言识别，要覆盖黄山话，词库还得补。", speaker: "说话人2"),
            TranscriptSegment(time: 18.2, text: "黄山话这边我这边能提供样本，祖上传下来的老录音也有。", speaker: "说话人1"),
            TranscriptSegment(time: 32.0, text: "第二是转写准确率，电流声要彻底解决。", speaker: "说话人2"),
            TranscriptSegment(time: 46.8, text: "高通的滤波器已经加上了，实机再验一下底噪。", speaker: "说话人3"),
            TranscriptSegment(time: 62.4, text: "第三是本地优先，录音不能上云，这个是硬要求。", speaker: "说话人1"),
            TranscriptSegment(time: 80.1, text: "同意，转写可以走本地模型，云端只做可选增强。", speaker: "说话人2"),
            TranscriptSegment(time: 96.5, text: "那就按这个方向排期，下周三给初版。", speaker: "说话人1"),
            TranscriptSegment(time: 112.0, text: "方言样本我整理成一个包，连同转写稿一起发群里。", speaker: "说话人1"),
            TranscriptSegment(time: 126.0, text: "词库最好按场景分，会议、访谈、课堂各一套。", speaker: "说话人3"),
            TranscriptSegment(time: 141.0, text: "底噪这块，我再拿三台机器跑一遍对比。", speaker: "说话人3"),
            TranscriptSegment(time: 158.0, text: "排期上给两周，第一周把离线模型接进来。", speaker: "说话人2"),
            TranscriptSegment(time: 176.0, text: "如果离线效果不够，就保留云端开关，默认关闭。", speaker: "说话人1"),
            TranscriptSegment(time: 195.0, text: "标签和纪要模板也顺手统一，别两套逻辑。", speaker: "说话人3"),
            TranscriptSegment(time: 214.0, text: "我来写验收清单，周五前发出来。", speaker: "说话人2"),
            TranscriptSegment(time: 232.0, text: "好，今天先到这里，辛苦大家。", speaker: "说话人1"),
            TranscriptSegment(time: 250.0, text: "会议记录我整理完就同步到飞书。", speaker: "说话人2"),
            TranscriptSegment(time: 270.0, text: "记得把黄山话样本标注好再归档。", speaker: "说话人1")
        ]

        return RecordingStore.Recording(
            id: UUID(),
            url: demoAudioURL(),
            title: "产品评审会议记录",
            createdAt: Date().addingTimeInterval(-3_600),
            duration: 312,
            byteSize: 4_200_000,
            transcript: segments.map(\.text).joined(separator: "\n"),
            markers: [RecordingMarker(time: 42, name: "方言样本", group: "重点", colorIndex: 0),
                      RecordingMarker(time: 128, name: "准确率待验", group: "待办", colorIndex: 1),
                      RecordingMarker(time: 65, name: "词库补充", group: "重点", colorIndex: 0),
                      RecordingMarker(time: 96, name: "电流声复测", group: "疑问", colorIndex: 2),
                      RecordingMarker(time: 190, name: "排期确认", group: "待办", colorIndex: 1),
                      RecordingMarker(time: 240, name: "本地优先", group: "其他", colorIndex: 3)],
            pinned: true,
            clips: [RecordingClip(name: "方言样本讨论", start: 42, end: 128),
                    RecordingClip(name: "本地优先结论", start: 190, end: 245)],
            segments: segments,
            mood: "积极",
            tags: ["方言识别", "产品评审"],
            notes: "待跟进：黄山话准确率实测"
        )
    }

    /// 生成一段合成的「类语音」音频（带起伏包络），    /// 这样演示模式下波形、时长、标记轨道都有真实数据可渲染。
    private static func demoAudioURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("demo-v2.m4a")
        if FileManager.default.fileExists(atPath: url.path),
           let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
           size > 10_000 {
            return url
        }

        let sampleRate = 16_000.0
        let seconds = 312.0
        let total = Int(sampleRate * seconds)
        let chunk = 32_768

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let file = try? AVAudioFile(forWriting: url,
                                          settings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                                                     AVSampleRateKey: sampleRate,
                                                     AVNumberOfChannelsKey: 1,
                                                     AVEncoderBitRateKey: 32_000],
                                          commonFormat: .pcmFormatFloat32,
                                          interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(chunk)) else {
            return url
        }

        // 分块写入，避免一次性分配整段 PCM
        var offset = 0
        while offset < total {
            let n = min(chunk, total - offset)
            guard let channel = buffer.floatChannelData?[0] else { break }
            for i in 0..<n {
                let t = Double(offset + i) / sampleRate
                // 每 3.2s 一个「语句」，其中前 2.7s 说话、后 0.5s 静音
                let phrase = fmod(t, 3.2)
                let speaking = phrase < 2.7
                // 音节级起伏：快速包络 + 句内渐弱，制造真实的强弱差
                let syllable = 0.35 + 0.65 * abs(sin(t * 2 * .pi * 2.3))
                let decay = max(0, 1 - phrase / 2.7)
                // 跨语句的宏观音量起伏，避免所有句段一样高
                let macro = 0.45 + 0.55 * abs(sin(t * 0.31))
                let env = speaking ? syllable * decay * macro : 0.015
                let carrier = sin(t * 2 * .pi * 180) * 0.6 + sin(t * 2 * .pi * 320) * 0.25
                channel[i] = Float(carrier * env * 0.5)
            }
            buffer.frameLength = AVAudioFrameCount(n)
            try? file.write(from: buffer)
            offset += n
        }
        return url
    }
}
