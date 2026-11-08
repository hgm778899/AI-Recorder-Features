import AVFoundation
import SwiftUI

/// 从音频文件生成静态波形数据（用于播放器展示）
@MainActor
final class WaveformAnalyzer: ObservableObject {
    @Published var bars: [Float] = []
    @Published var isAnalyzing = false

    func analyze(url: URL, barCount: Int = 120) {
        bars = []
        isAnalyzing = true

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let file = try AVAudioFile(forReading: url)
                let totalFrames = UInt32(file.length)
                if totalFrames == 0 {
                    Task { @MainActor in
                        self.isAnalyzing = false
                        self.bars = Array(repeating: 0.15, count: barCount)
                    }
                    return
                }

                // 流式分块统计峰值，避免整文件载入内存
                let rawPeaks = streamPeakBars(file: file, barCount: barCount, decimate: 8)

                let peaks: [Float]
                let peakMax = rawPeaks.max() ?? 0
                if peakMax > 0.0005 {
                    let scale = min(8.0, 0.95 / peakMax)
                    peaks = rawPeaks.map { min(1.0, max(0.05, $0 * scale)) }
                } else {
                    peaks = Array(repeating: 0.05, count: barCount)
                }

                Task { @MainActor in
                    self.bars = peaks
                    self.isAnalyzing = false
                }
            } catch {
                Task { @MainActor in self.isAnalyzing = false }
            }
        }
    }
}

/// 流式读取音频文件，按 barCount 个桶累计每个桶内的峰值。
/// 分块读取（65536 帧）而非整段载入内存，适合长录音；decimate 控制抽样步长。
func streamPeakBars(file: AVAudioFile, barCount: Int, decimate: Int = 4) -> [Float] {
    let format = file.processingFormat
    let totalFrames = file.length
    guard totalFrames > 0 else { return [] }

    var peaks = [Float](repeating: 0, count: barCount)
    let chunk: AVAudioFrameCount = 65536
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return peaks }

    var read: AVAudioFramePosition = 0
    while read < totalFrames {
        let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), totalFrames - read))
        do { try file.read(into: buffer, frameCount: n) } catch { break }
        let count = Int(buffer.frameLength)
        guard count > 0, let data = buffer.floatChannelData?[0] else { break }
        let base = read
        var i = 0
        while i < count {
            let frac = Double(base + AVAudioFramePosition(i)) / Double(totalFrames)
            let bucket = min(barCount - 1, max(0, Int(frac * Double(barCount))))
            let v = abs(data[i])
            if v > peaks[bucket] { peaks[bucket] = v }
            i += decimate
        }
        read += AVAudioFramePosition(count)
        if count < Int(n) { break }
    }
    return peaks
}
