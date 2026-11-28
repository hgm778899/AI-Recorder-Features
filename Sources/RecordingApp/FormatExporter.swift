import Foundation
import AVFoundation
import AudioToolbox

/// 多格式导出：WAV / MP3 / M4A。
enum FormatExporter {

    enum ExportError: LocalizedError {
        case readFailed, writeFailed, convertFailed
        var errorDescription: String? {
            switch self {
            case .readFailed: return String(localized: "无法读取源音频")
            case .writeFailed: return String(localized: "写入失败")
            case .convertFailed: return String(localized: "格式转换失败")
            }
        }
    }

    // MARK: WAV（16-bit PCM）
    static func exportWAV(src: URL, dst: URL) throws {
        guard let input = try? AVAudioFile(forReading: src) else { throw ExportError.readFailed }
        let format = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        guard let out = try? AVAudioFile(forWriting: dst, settings: settings) else { throw ExportError.writeFailed }
        let cap: AVAudioFrameCount = 65536
        guard let buf = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: cap) else { throw ExportError.readFailed }
        while input.framePosition < input.length {
            do { try input.read(into: buf) } catch { break }
            guard buf.frameLength > 0 else { break }
            do { try out.write(from: buf) } catch { throw ExportError.writeFailed }
        }
    }

    // MARK: MP3（ExtAudioFile 编码）
    static func exportMP3(src: URL, dst: URL) throws {
        var inRef: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(src as CFURL, &inRef) == noErr, let inRef else { throw ExportError.readFailed }
        defer { ExtAudioFileDispose(inRef) }

        var fileFmt = AudioStreamBasicDescription()
        var sz = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        ExtAudioFileGetProperty(inRef, kExtAudioFileProperty_FileDataFormat, &sz, &fileFmt)

        var clientFmt = AudioStreamBasicDescription()
        clientFmt.mSampleRate = fileFmt.mSampleRate
        clientFmt.mFormatID = kAudioFormatLinearPCM
        clientFmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
        clientFmt.mChannelsPerFrame = fileFmt.mChannelsPerFrame
        clientFmt.mBitsPerChannel = 32
        clientFmt.mFramesPerPacket = 1
        clientFmt.mBytesPerFrame = 4 * fileFmt.mChannelsPerFrame
        clientFmt.mBytesPerPacket = clientFmt.mBytesPerFrame
        ExtAudioFileSetProperty(inRef, kExtAudioFileProperty_ClientDataFormat, sz, &clientFmt)

        var outFmt = AudioStreamBasicDescription()
        outFmt.mSampleRate = fileFmt.mSampleRate
        outFmt.mFormatID = kAudioFormatMPEGLayer3
        outFmt.mChannelsPerFrame = fileFmt.mChannelsPerFrame
        var outRef: ExtAudioFileRef?
        guard ExtAudioFileCreateWithURL(dst as CFURL, kAudioFileMP3Type, &outFmt, nil, 0, &outRef) == noErr,
              let outRef else { throw ExportError.convertFailed }
        defer { ExtAudioFileDispose(outRef) }
        ExtAudioFileSetProperty(outRef, kExtAudioFileProperty_ClientDataFormat, sz, &clientFmt)

        let frames: UInt32 = 8192
        let abl = AudioBufferList.allocate(maximumBuffers: Int(clientFmt.mChannelsPerFrame))
        defer { free(abl.unsafeMutablePointer) }
        for ch in 0..<Int(clientFmt.mChannelsPerFrame) {
            abl[ch].mNumberChannels = 1
            abl[ch].mDataByteSize = frames * 4
            abl[ch].mData = malloc(Int(frames * 4))
        }
        defer { for ch in 0..<Int(clientFmt.mChannelsPerFrame) { free(abl[ch].mData) } }

        while true {
            var n = frames
            let st = ExtAudioFileRead(inRef, &n, abl.unsafeMutablePointer)
            if st != noErr || n == 0 { break }
            if ExtAudioFileWrite(outRef, n, abl.unsafeMutablePointer) != noErr { throw ExportError.writeFailed }
        }
    }

    // MARK: M4A（AAC）
    static func exportM4A(src: URL, dst: URL) async throws {
        let asset = AVURLAsset(url: src)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ExportError.convertFailed
        }
        try? FileManager.default.removeItem(at: dst)
        if #available(macOS 15.0, iOS 18.0, *) {
            try await session.export(to: dst, as: .m4a)
        } else {
            session.outputURL = dst
            session.outputFileType = .m4a
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { c.resume() }
            }
            guard session.status == .completed else { throw ExportError.convertFailed }
        }
    }
}
