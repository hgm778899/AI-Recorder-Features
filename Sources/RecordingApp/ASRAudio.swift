import Foundation
import AVFoundation

/// ASR 共享音频工具：任意音频 → 16kHz 单声道 16bit。
enum ASRAudio {
    /// 读取并线性重采样为 16k 单声道 Int16（按范围读取，避免整段加载）。
    nonisolated static func samples16k(url: URL, from startSample: Int = 0, maxSamples: Int = .max) throws -> [Int16] {
        let file = try AVAudioFile(forReading: url)
        let sr = file.processingFormat.sampleRate
        guard sr > 0 else { return [] }
        let startFrame = AVAudioFramePosition(Double(startSample) / 16000.0 * sr)
        let maxFrames = AVAudioFrameCount(Double(maxSamples) / 16000.0 * sr)
        file.framePosition = min(startFrame, file.length)
        let remaining = AVAudioFrameCount(file.length - file.framePosition)
        let toRead = AVAudioFrameCount(min(AVAudioFrameCount(remaining), maxFrames))
        guard toRead > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: toRead) else { return [] }
        try file.read(into: buf)
        guard let ch = buf.floatChannelData?[0] else { return [] }
        let n = Int(buf.frameLength)
        let ratio = 16000.0 / sr
        let outN = Int(Double(n) * ratio)
        var out: [Int16] = []
        out.reserveCapacity(outN)
        for j in 0..<outN {
            let src = Double(j) / ratio
            let i0 = min(Int(src), n - 1)
            let i1 = min(i0 + 1, n - 1)
            let frac = Float(src - Double(i0))
            let v = ch[i0] * (1 - frac) + ch[i1] * frac
            out.append(Int16(max(-1, min(1, v)) * 32767))
        }
        return out
    }

    /// 16k Int16 采样打包为 WAV（PCM16 mono）。
    nonisolated static func wav(samples: [Int16]) -> Data {
        var data = Data()
        let byteRate = 16000 * 2
        let dataSize = samples.count * 2
        func appendASCII(_ s: String) { data.append(s.data(using: .ascii)!) }
        func appendLE32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func appendLE16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        appendASCII("RIFF"); appendLE32(UInt32(36 + dataSize)); appendASCII("WAVE")
        appendASCII("fmt "); appendLE32(16); appendLE16(1); appendLE16(1)
        appendLE32(16000); appendLE32(UInt32(byteRate)); appendLE16(2); appendLE16(16)
        appendASCII("data"); appendLE32(UInt32(dataSize))
        samples.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                data.append(contentsOf: UnsafeRawBufferPointer(start: base, count: dataSize))
            }
        }
        return data
    }

    /// 直接读音频文件为 WAV。
    nonisolated static func wav16k(url: URL) throws -> Data {
        wav(samples: try samples16k(url: url))
    }
}