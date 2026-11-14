import SwiftUI
import AVFoundation

/// 录音链路自检（开发用）：`--selftest-record`
///
/// 自动录 3 秒 → 停止 → 分析文件（时长、峰值、RMS），
/// 结果打印到控制台，便于在真机上定位「录音没声音」这类问题。
struct RecordSelfTest: View {
    @State private var log: [String] = []
    @State private var running = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("录音自检")
                    .font(.system(size: 18, weight: .bold))
                Text(running ? "测试中…" : "完成")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Divider()
                ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .task { await run() }
    }

    private func emit(_ s: String) {
        log.append(s)
        print("[SELFTEST] \(s)")
    }

    private func run() async {
        running = true
        defer { running = false }

        // 1) 权限
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        emit("麦克风权限: \(granted)")
        guard granted else { emit("✗ 权限被拒绝，无法测试"); return }

        // 2) 设备
        let devices = AudioRecorder.discoverDevices()
        emit("可用输入设备: \(devices.count)")
        for d in devices { emit("  · \(d.localizedName) [\(d.uniqueID)]") }
        guard let device = devices.first ?? AVCaptureDevice.default(for: .audio) else {
            emit("✗ 没有可用的麦克风设备"); return
        }
        emit("使用设备: \(device.localizedName)")

        // 3) 录音
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("selftest-\(Int(Date().timeIntervalSince1970)).m4a")
        emit("目标文件: \(url.lastPathComponent)")

        let session = AVAudioSession.sharedInstance()
        emit("AudioSession: category=\(session.category.rawValue) mode=\(session.mode.rawValue) sr=\(Int(session.sampleRate)) inputAvailable=\(session.isInputAvailable)")

        let recorder = AudioRecorder()
        do {
            try await recorder.start(device: device, to: url)
        } catch {
            emit("✗ 启动失败: \(error.localizedDescription)")
            return
        }
        emit("已开始录音，等待 3 秒…")

        // 期间采样电平
        for i in 0..<6 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            let d = recorder.diagnostics
            emit("  t=\((i + 1) * 500)ms running=\(d.running) callbacks=\(d.callbacks) level=\(String(format: "%.4f", d.level)) frames=\(d.frames) [\(d.format)]")
        }

        let saved = await recorder.stop()
        emit("停止，返回 URL: \(saved?.lastPathComponent ?? "nil")")
        guard let out = saved else { emit("✗ 没有返回录音文件"); return }

        // 4) 分析
        let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        emit("文件大小: \(size) 字节")

        guard let file = try? AVAudioFile(forReading: out) else {
            emit("✗ 无法打开录音文件"); return
        }
        let dur = Double(file.length) / file.processingFormat.sampleRate
        emit("时长: \(String(format: "%.2f", dur)) 秒，采样率 \(Int(file.processingFormat.sampleRate))，声道 \(file.processingFormat.channelCount)")

        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                         frameCapacity: AVAudioFrameCount(min(file.length, 48000 * 4))) else {
            emit("✗ 无法分配缓冲"); return
        }
        try? file.read(into: buf)
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else {
            emit("✗ 读取不到样本"); return
        }
        var peak: Float = 0
        var sum: Double = 0
        for i in 0..<Int(buf.frameLength) {
            let v = abs(ch[i])
            if v > peak { peak = v }
            sum += Double(v) * Double(v)
        }
        let rms = sqrt(sum / Double(buf.frameLength))
        emit("峰值: \(String(format: "%.5f", peak))")
        emit("RMS: \(String(format: "%.5f", rms))")

        if peak < 0.001 {
            emit("✗✗ 判定：录音是静音（链路有问题）")
        } else if peak < 0.05 {
            emit("⚠ 判定：音量偏低（约 \(-20 * log10(peak)) dBFS 峰值）")
        } else {
            emit("✓ 判定：录音正常（峰值 \(String(format: "%.1f", 20 * log10(peak))) dBFS）")
        }
    }
}
