import Foundation
import AVFoundation
import Accelerate

/// 说话人声学特征：基频(F0) + 频谱质心 + 过零率 + 能量。
/// 比单一过零率更能区分不同说话人。
enum SpeakerFeatures {

    /// 提取 [start,end) 区间的特征向量（最多取 2 秒，控制开销）
    static func extract(url: URL, start: Double, end: Double) -> [Double]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let sr = file.processingFormat.sampleRate
        guard sr > 0 else { return nil }
        let startF = AVAudioFramePosition(max(0, start) * sr)
        let endF = min(file.length, AVAudioFramePosition((end == .infinity ? start + 2 : min(end, start + 2)) * sr))
        guard endF > startF else { return nil }
        file.framePosition = startF

        var samples: [Float] = []
        let cap = Int(sr * 2)
        let chunk: AVAudioFrameCount = 16384
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { return nil }
        var pos = startF
        while pos < endF && samples.count < cap {
            let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), endF - pos))
            do { try file.read(into: buf, frameCount: n) } catch { break }
            let c = Int(buf.frameLength)
            guard c > 0, let d = buf.floatChannelData?[0] else { break }
            samples.append(contentsOf: UnsafeBufferPointer(start: d, count: c))
            pos += AVAudioFramePosition(c)
        }
        guard samples.count > 512 else { return nil }
        return features(samples: samples, sr: sr)
    }

    static func features(samples: [Float], sr: Double) -> [Double] {
        let n = samples.count
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(n))
        var zc = 0
        for i in 1..<n where (samples[i] >= 0) != (samples[i-1] >= 0) { zc += 1 }
        let zcr = Double(zc) / Double(n)
        let f0 = pitch(samples, sr: sr)
        let cent = spectralCentroid(samples, sr: sr)
        return [f0 / 400.0, cent / (sr / 2), zcr, Double(rms)]
    }

    // 自相关法估基频（降采样到 ~8k，取 70-400Hz）
    private static func pitch(_ x: [Float], sr: Double) -> Double {
        let factor = max(1, Int(sr / 8000))
        var down: [Float] = []
        down.reserveCapacity(x.count / factor)
        for i in stride(from: 0, to: x.count, by: factor) { down.append(x[i]) }
        let dsr = sr / Double(factor)
        let win = min(1024, down.count)
        guard win > 128 else { return 0 }
        let minLag = Int(dsr / 400), maxLag = min(Int(dsr / 70), win - 1)
        guard maxLag > minLag else { return 0 }
        let off = (down.count - win) / 2

        // 去均值：自相关法必须去直流偏置，否则恒定信号（直流/静音）在所有 lag 上
        // 自相关相同且最大，会被误判成 minLag 对应的伪基频（恒为 400Hz 上界）。
        var mean: Float = 0
        vDSP_meanv(down, 1, &mean, vDSP_Length(down.count))
        var window = Array(down[off..<off+win])
        var meanWin: Float = 0
        vDSP_meanv(window, 1, &meanWin, vDSP_Length(win))
        for i in 0..<window.count { window[i] -= meanWin }

        var energy: Float = 0
        vDSP_dotpr(window, 1, window, 1, &energy, vDSP_Length(win))
        // 去均值后能量过小说明是恒定信号（直流/静音），没有基频
        guard energy > 1e-6 else { return 0 }
        var bestLag = 0; var bestVal: Float = -1
        for lag in minLag...maxLag {
            var corr: Float = 0
            let len = win - lag
            let a = Array(down[off..<off+len]).map { $0 - meanWin }
            let b = Array(down[off+lag..<off+lag+len]).map { $0 - meanWin }
            vDSP_dotpr(a, 1, b, 1, &corr, vDSP_Length(len))
            let norm = corr / energy
            if norm > bestVal { bestVal = norm; bestLag = lag }
        }
        guard bestLag > 0, bestVal > 0.3 else { return 0 }
        return dsr / Double(bestLag)
    }

    // FFT 频谱质心
    private static func spectralCentroid(_ x: [Float], sr: Double) -> Double {
        let log2n = 11
        let n = 1 << log2n
        guard x.count >= n else { return 0 }
        let off = (x.count - n) / 2
        var real = Array(x[off..<off+n])
        var imag = [Float](repeating: 0, count: n)
        for i in 0..<n { real[i] *= 0.5 - 0.5 * cos(2 * .pi * Float(i) / Float(n - 1)) }
        guard let setup = vDSP_create_fftsetup(vDSP_Length(log2n), FFTRadix(kFFTRadix2)) else { return 0 }
        defer { vDSP_destroy_fftsetup(setup) }
        let mag = real.withUnsafeMutableBufferPointer { rp -> [Float] in
            imag.withUnsafeMutableBufferPointer { ip -> [Float] in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2n), FFTDirection(FFT_FORWARD))
                var m = [Float](repeating: 0, count: n/2)
                vDSP_zvmags(&split, 1, &m, 1, vDSP_Length(n/2))
                return m
            }
        }
        var sumMag: Float = 0, sumWM: Float = 0
        for i in 0..<n/2 { sumMag += mag[i]; sumWM += Float(i) * mag[i] }
        return sumMag > 1e-6 ? Double(sumWM / sumMag) * sr / Double(n) : 0
    }
}
