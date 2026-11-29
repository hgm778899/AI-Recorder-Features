import Foundation
import AVFoundation

/// ASR 共享音频工具：任意音频 → 16kHz 单声道 16bit。
enum ASRAudio {
    /// 读取并重采样为 16k 单声道 Int16（按范围读取，避免整段加载）。
    /// 重采样委托给 `AudioResample`（含抗混叠），与实时字幕路径共用同一份逻辑。
    nonisolated static func samples16k(url: URL, from startSample: Int = 0, maxSamples: Int = .max) throws -> [Int16] {
        let file = try AVAudioFile(forReading: url)
        let sr = file.processingFormat.sampleRate
        guard sr > 0 else { return [] }
        let startFrame = AVAudioFramePosition(Double(startSample) / 16000.0 * sr)
        file.framePosition = min(startFrame, file.length)
        let remaining = AVAudioFrameCount(file.length - file.framePosition)
        // maxSamples 默认 Int.max 时，Double(Int.max)/16000*sr 超出 UInt32，
        // 浮点转整型的溢出在 Swift 里直接 trap —— 必须钳制后再转换
        let rawCap = Double(maxSamples) / 16000.0 * sr
        let maxFrames: AVAudioFrameCount = rawCap >= Double(UInt32.max)
            ? UInt32.max : AVAudioFrameCount(rawCap)
        let toRead = AVAudioFrameCount(min(AVAudioFrameCount(remaining), maxFrames))
        guard toRead > 0 else { return [] }

        // 循环分块读取：AVAudioFile.read(into:) 对大缓冲区不保证一次读满，
        // 单次读会静默截断尾部（实测 96000 帧只回 95232），必须循环读到目标长度。
        var out: [Int16] = []
        out.reserveCapacity(Int(Double(toRead) * 16000.0 / sr))
        let chunkFrames = min(toRead, 8192)
        var framesLeft = toRead
        while framesLeft > 0 {
            let take = AVAudioFrameCount(min(framesLeft, chunkFrames))
            guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: take) else { break }
            try file.read(into: buf)
            let got = Int(buf.frameLength)
            if got == 0 { break }
            guard let speech = AudioResample.toSpeechFormat(buf),
                  let ch = speech.floatChannelData?[0] else { break }
            for j in 0..<Int(speech.frameLength) {
                out.append(Int16(max(-1, min(1, ch[j])) * 32767))
            }
            framesLeft = AVAudioFrameCount(Int(framesLeft) - got)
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