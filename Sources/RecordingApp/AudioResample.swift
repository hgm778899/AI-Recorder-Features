import Foundation
import AVFoundation

/// 音频重采样工具：任意 PCM 缓冲 → 16 kHz 单声道 float32（语音识别输入格式）。
enum AudioResample {
    /// 语音识别的标准采样率
    static let speechSampleRate: Double = 16000

    /// 转成语音识别输入格式。
    ///
    /// 降采样时先做滑动平均抗混叠，再线性插值抽取：
    /// 朴素抽取会把高频折叠进语音频带（48k → 16k 时 12 kHz 会镜像到 4 kHz），
    /// 污染识别输入，实测明显多出错字。
    static func toSpeechFormat(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0 else { return nil }

        // 已经是目标格式：原样返回
        if buffer.format.sampleRate == speechSampleRate && buffer.format.channelCount == 1 {
            return buffer
        }

        guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                               sampleRate: speechSampleRate, channels: 1,
                                               interleaved: false) else {
            return nil
        }

        let ratio = speechSampleRate / buffer.format.sampleRate
        let targetFrames = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
        guard targetFrames > 0 else { return nil }

        guard let target = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: targetFrames) else {
            return nil
        }
        target.frameLength = targetFrames

        guard let src = buffer.floatChannelData, let dst = target.floatChannelData else { return nil }

        let srcFrames = Int(buffer.frameLength)
        let dstFrames = Int(targetFrames)
        let srcChannels = Int(buffer.format.channelCount)

        // 1) 多声道 → mono（平均）
        var monoSrc = [Float](repeating: 0, count: srcFrames)
        if srcChannels == 1 {
            monoSrc.withUnsafeMutableBufferPointer { dstPtr in
                dstPtr.baseAddress!.update(from: src[0], count: srcFrames)
            }
        } else {
            for ch in 0..<srcChannels {
                let input = src[ch]
                let norm = 1.0 / Float(srcChannels)
                for i in 0..<srcFrames {
                    monoSrc[i] += input[i] * norm
                }
            }
        }

        // 2) 降采样时滑动平均抗混叠（前缀和实现，O(n)）。
        //    窗长取 2×(fs_in/fs_out)：3 点窗在 48k→16k 时对 10 kHz 只衰减到 0.51，
        //    混叠分量仍有一半幅度；6 点窗衰减到 0.19，且 2 kHz 语音频带保留 0.90。
        if ratio < 1.0 {
            let boxcar = 2 * max(1, Int(1.0 / ratio))
            if boxcar > 1 {
                let half = boxcar / 2
                var prefix = [Float](repeating: 0, count: srcFrames + 1)
                for i in 0..<srcFrames { prefix[i + 1] = prefix[i] + monoSrc[i] }
                for i in 0..<srcFrames {
                    let lo = max(0, i - half)
                    let hi = min(srcFrames, lo + boxcar)
                    monoSrc[i] = (prefix[hi] - prefix[lo]) / Float(hi - lo)
                }
            }
        }

        // 3) 线性插值抽取到目标长度
        for i in 0..<dstFrames {
            let srcIdx = Double(i) / ratio
            let i0 = min(Int(srcIdx), srcFrames - 1)
            let i1 = min(i0 + 1, srcFrames - 1)
            let frac = Float(srcIdx - Double(i0))
            dst[0][i] = monoSrc[i0] * (1 - frac) + monoSrc[i1] * frac
        }

        return target
    }
}
