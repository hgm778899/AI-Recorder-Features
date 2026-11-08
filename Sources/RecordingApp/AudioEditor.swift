import Foundation
import AVFoundation
import CoreMedia

/// 音质评分结果
struct AudioQuality {
    let score: Int          // 0-100
    let snrDB: Double       // 信噪比（dB）
    let clipping: Bool      // 是否削波
    let hint: String
}

/// 音频编辑：裁剪、去头尾静音、音量标准化 + 轻量降噪
enum AudioEditor {

    enum EditError: LocalizedError {
        case exportFailed
        case noAudio
        case nothingToRemove
        case tooFew

        var errorDescription: String? {
            switch self {
            case .exportFailed: return String(localized: "音频处理失败")
            case .noAudio: return String(localized: "没有可用的音频数据")
            case .nothingToRemove: return String(localized: "没有找到足够长的静音段")
            case .tooFew: return String(localized: "至少需要两条录音才能合并")
            }
        }
    }

    // MARK: - 裁剪（保留指定区间）
    static func trim(url: URL, from start: Double, to end: Double) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard end > start + 0.05 else { throw EditError.noAudio }

        let outExt = url.pathExtension.lowercased() == "caf" ? "m4a" : url.pathExtension.lowercased()
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(outExt)
        try? FileManager.default.removeItem(at: out)

        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw EditError.exportFailed
        }
        exporter.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: end - start, preferredTimescale: 600)
        )

        if #available(macOS 15.0, iOS 18.0, *) {
            try await exporter.export(to: out, as: .m4a)
        } else {
            exporter.outputURL = out
            exporter.outputFileType = .m4a
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { cont.resume() }
            }
            if exporter.status != .completed { throw EditError.exportFailed }
        }
        return out
    }

    // MARK: - 合并多段录音
    /// 按传入顺序把多段音频拼成一条 M4A，返回新文件 URL
    static func merge(urls: [URL]) async throws -> URL {
        let valid = urls.filter { (try? AVAudioFile(forReading: $0)) != nil }
        guard valid.count >= 2 else { throw EditError.tooFew }

        let composition = AVMutableComposition()
        guard let compTrack = composition.addMutableTrack(withMediaType: .audio,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw EditError.exportFailed
        }

        var insertAt = CMTime.zero
        var inserted = false
        for url in valid {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            guard duration.seconds > 0 else { continue }
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            try compTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: track, at: insertAt)
            insertAt = CMTimeAdd(insertAt, duration)
            inserted = true
        }
        guard inserted else { throw EditError.noAudio }

        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: out)

        guard let exporter = AVAssetExportSession(asset: composition,
                                                  presetName: AVAssetExportPresetAppleM4A) else {
            throw EditError.exportFailed
        }
        if #available(macOS 15.0, iOS 18.0, *) {
            try await exporter.export(to: out, as: .m4a)
        } else {
            exporter.outputURL = out
            exporter.outputFileType = .m4a
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { cont.resume() }
            }
            if exporter.status != .completed { throw EditError.exportFailed }
        }
        return out
    }

    // MARK: - 检测有效音频区间（去掉头尾静音）
    /// - Returns: (start, end) 秒；整段都是静音时返回 nil
    static func detectVoiceRange(url: URL, thresholdDB: Float = -45, padding: Double = 0.25) -> (Double, Double)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let sr = format.sampleRate
        guard sr > 0 else { return nil }

        let totalFrames = AVAudioFramePosition(file.length)
        guard totalFrames > 1 else { return nil }

        // 分块读完，记录每个窗口的峰值
        let windowFrames = AVAudioFrameCount(max(256, Int(sr * 0.02)))   // 20ms
        let threshold = powf(10, thresholdDB / 20)
        let maxRead: AVAudioFrameCount = 65536

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxRead) else { return nil }

        var firstVoice: AVAudioFramePosition? = nil
        var lastVoice: AVAudioFramePosition? = nil
        var scanned: AVAudioFramePosition = 0

        while scanned < totalFrames {
            let remaining = AVAudioFrameCount(min(AVAudioFramePosition(maxRead), totalFrames - scanned))
            guard remaining > 0 else { break }
            buffer.frameLength = 0
            do {
                try file.read(into: buffer, frameCount: remaining)
            } catch { break }
            let n = Int(buffer.frameLength)
            guard n > 0, let data = buffer.floatChannelData?[0] else { break }

            var offset = 0
            while offset < n {
                let end = min(n, offset + Int(windowFrames))
                var peak: Float = 0
                var i = offset
                while i < end {
                    let v = abs(data[i])
                    if v > peak { peak = v }
                    i += 1
                }
                if peak >= threshold {
                    if firstVoice == nil { firstVoice = scanned + AVAudioFramePosition(offset) }
                    lastVoice = scanned + AVAudioFramePosition(end)
                }
                offset = end
            }
            scanned += AVAudioFramePosition(n)
        }

        guard let first = firstVoice, let last = lastVoice else { return nil }
        let start = max(0, Double(first) / sr - padding)
        let endTime = min(Double(totalFrames) / sr, Double(last) / sr + padding)
        guard endTime > start + 0.1 else { return nil }
        return (start, endTime)
    }

    // MARK: - 音量标准化 + 轻量降噪
    /// 峰值归一到 -1 dBFS，并按噪声门衰减底噪
    static func normalizeAndDenoise(url: URL, targetDB: Float = -1, gateDB: Float = -46) async throws -> URL {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory
        let pcmURL = tmpDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")

        guard let input = try? AVAudioFile(forReading: url) else { throw EditError.noAudio }
        let format = input.processingFormat
        let totalFrames = AVAudioFramePosition(input.length)
        guard totalFrames > 0 else { throw EditError.noAudio }

        // 第一遍：找峰值
        var peak: Float = 0
        do {
            let chunk: AVAudioFrameCount = 65536
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw EditError.noAudio }
            var read: AVAudioFramePosition = 0
            while read < totalFrames {
                let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), totalFrames - read))
                try input.read(into: buf, frameCount: n)
                if let d = buf.floatChannelData?[0] {
                    for i in 0..<Int(buf.frameLength) {
                        let v = abs(d[i])
                        if v > peak { peak = v }
                    }
                }
                read += AVAudioFramePosition(buf.frameLength)
                if buf.frameLength == 0 { break }
            }
        }

        guard peak > 0.0001 else { throw EditError.noAudio }
        let targetPeak = powf(10, targetDB / 20)
        let gain = min(targetPeak / peak, 12.0)   // 最多放大 12 倍，避免把噪声推到爆
        let gate = powf(10, gateDB / 20)

        // 第二遍：施加增益 + 噪声门，写出 CAF
        let out = try AVAudioFile(forWriting: pcmURL, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ])

        guard let inFile = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: inFile.processingFormat, frameCapacity: 65536) else {
            throw EditError.noAudio
        }
        let channels = Int(inFile.processingFormat.channelCount)
        var read: AVAudioFramePosition = 0
        while read < totalFrames {
            let n = AVAudioFrameCount(min(65536, totalFrames - read))
            try inFile.read(into: buf, frameCount: n)
            guard buf.frameLength > 0 else { break }

            if let chans = buf.floatChannelData {
                for ch in 0..<channels {
                    let p = chans[ch]
                    for i in 0..<Int(buf.frameLength) {
                        let v = p[i] * gain
                        p[i] = abs(v) < gate ? 0 : max(-1, min(1, v))
                    }
                }
            }
            try out.write(from: buf)
            read += AVAudioFramePosition(buf.frameLength)
        }

        // CAF → M4A
        let m4a = tmpDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
        let asset = AVURLAsset(url: pcmURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw EditError.exportFailed
        }
        if #available(macOS 15.0, iOS 18.0, *) {
            try await exporter.export(to: m4a, as: .m4a)
        } else {
            exporter.outputURL = m4a
            exporter.outputFileType = .m4a
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { cont.resume() }
            }
            if exporter.status != .completed { throw EditError.exportFailed }
        }
        try? fm.removeItem(at: pcmURL)
        return m4a
    }

    // MARK: - 长静音跳剪
    /// 删除所有长于 minSilence 的静音段，返回新文件与被删掉的秒数
    static func removeLongSilences(url: URL,
                                   minSilence: Double = 1.0,
                                   thresholdDB: Float = -42,
                                   padding: Double = 0.12) async throws -> (url: URL, removed: Double) {
        guard let silences = silentRanges(url: url, thresholdDB: thresholdDB) else {
            throw EditError.noAudio
        }

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0.2 else { throw EditError.noAudio }

        // 只处理够长的静音，并向内收 padding，避免切到字头字尾
        let removable = silences.compactMap { range -> (Double, Double)? in
            let s = range.0 + padding
            let e = range.1 - padding
            guard e - s >= minSilence else { return nil }
            return (s, e)
        }
        guard !removable.isEmpty else { throw EditError.nothingToRemove }

        // 求补集 = 需要保留的区间
        var keep: [(Double, Double)] = []
        var cursor = 0.0
        for (s, e) in removable.sorted(by: { $0.0 < $1.0 }) {
            if s > cursor { keep.append((cursor, min(s, duration))) }
            cursor = max(cursor, e)
        }
        if cursor < duration { keep.append((cursor, duration)) }

        let kept = keep.reduce(0.0) { $0 + max(0, $1.1 - $1.0) }
        let removed = max(0, duration - kept)
        guard removed > 0.2, !keep.isEmpty else { throw EditError.nothingToRemove }

        // 拼接保留段
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw EditError.noAudio
        }
        let composition = AVMutableComposition()
        guard let compTrack = composition.addMutableTrack(withMediaType: .audio,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw EditError.exportFailed
        }

        var insertAt = CMTime.zero
        for (s, e) in keep {
            let range = CMTimeRange(start: CMTime(seconds: s, preferredTimescale: 600),
                                    duration: CMTime(seconds: max(0.01, e - s), preferredTimescale: 600))
            try compTrack.insertTimeRange(range, of: track, at: insertAt)
            insertAt = CMTimeAdd(insertAt, range.duration)
        }

        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: out)

        guard let exporter = AVAssetExportSession(asset: composition,
                                                  presetName: AVAssetExportPresetAppleM4A) else {
            throw EditError.exportFailed
        }
        if #available(macOS 15.0, iOS 18.0, *) {
            try await exporter.export(to: out, as: .m4a)
        } else {
            exporter.outputURL = out
            exporter.outputFileType = .m4a
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { cont.resume() }
            }
            if exporter.status != .completed { throw EditError.exportFailed }
        }
        return (out, removed)
    }

    /// 扫描整段音频，返回所有静音区间
    private static func silentRanges(url: URL, thresholdDB: Float) -> [(Double, Double)]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let sr = format.sampleRate
        guard sr > 0 else { return nil }

        let totalFrames = AVAudioFramePosition(file.length)
        guard totalFrames > 0 else { return nil }

        let windowFrames = max(1, Int(sr * 0.02))
        let threshold = powf(10, thresholdDB / 20)
        let chunk: AVAudioFrameCount = 65536

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }

        var ranges: [(Double, Double)] = []
        var silentStart: Double?
        var scanned: AVAudioFramePosition = 0

        while scanned < totalFrames {
            let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), totalFrames - scanned))
            guard n > 0 else { break }
            do { try file.read(into: buffer, frameCount: n) } catch { break }
            let count = Int(buffer.frameLength)
            guard count > 0, let data = buffer.floatChannelData?[0] else { break }

            var offset = 0
            while offset < count {
                let end = min(count, offset + windowFrames)
                var peak: Float = 0
                var i = offset
                while i < end {
                    let v = abs(data[i])
                    if v > peak { peak = v }
                    i += 1
                }
                let time = Double(scanned + AVAudioFramePosition(offset)) / sr
                if peak < threshold {
                    if silentStart == nil { silentStart = time }
                } else if let start = silentStart {
                    ranges.append((start, time))
                    silentStart = nil
                }
                offset = end
            }
            scanned += AVAudioFramePosition(count)
        }

        if let start = silentStart {
            ranges.append((start, Double(totalFrames) / sr))
        }
        return ranges
    }

    // MARK: - 删除用户选中的区间（拼接剩余段）
    /// 删除多个选中区间，返回拼接后的新文件与删除总时长
    static func cutRanges(url: URL, ranges: [(Double, Double)]) async throws -> (url: URL, removed: Double) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0.2 else { throw EditError.noAudio }

        // 合并重叠区间，按起始排序
        let sorted = ranges.sorted(by: { $0.0 < $1.0 })
        var merged: [(Double, Double)] = []
        for r in sorted {
            if let last = merged.last, r.0 <= last.1 {
                merged[merged.count - 1] = (last.0, max(last.1, r.1))
            } else {
                merged.append(r)
            }
        }

        // 裁剪到有效范围
        merged = merged.compactMap { r -> (Double, Double)? in
            let s = max(0, min(r.0, duration))
            let e = max(0, min(r.1, duration))
            guard e - s > 0.05 else { return nil }
            return (s, e)
        }

        guard !merged.isEmpty else { throw EditError.nothingToRemove }

        // 求补集 = 保留区间
        var keep: [(Double, Double)] = []
        var cursor = 0.0
        for (s, e) in merged {
            if s > cursor { keep.append((cursor, s)) }
            cursor = max(cursor, e)
        }
        if cursor < duration { keep.append((cursor, duration)) }

        let kept = keep.reduce(0.0) { $0 + max(0, $1.1 - $1.0) }
        let removed = max(0, duration - kept)
        guard removed > 0.05 else { throw EditError.nothingToRemove }

        // 拼接
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw EditError.noAudio
        }
        let composition = AVMutableComposition()
        guard let compTrack = composition.addMutableTrack(withMediaType: .audio,
                                                         preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw EditError.exportFailed
        }

        var insertAt = CMTime.zero
        for (s, e) in keep {
            let range = CMTimeRange(start: CMTime(seconds: s, preferredTimescale: 600),
                                    duration: CMTime(seconds: max(0.01, e - s), preferredTimescale: 600))
            try compTrack.insertTimeRange(range, of: track, at: insertAt)
            insertAt = CMTimeAdd(insertAt, range.duration)
        }

        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: out)

        guard let exporter = AVAssetExportSession(asset: composition,
                                                  presetName: AVAssetExportPresetAppleM4A) else {
            throw EditError.exportFailed
        }
        if #available(macOS 15.0, iOS 18.0, *) {
            try await exporter.export(to: out, as: .m4a)
        } else {
            exporter.outputURL = out
            exporter.outputFileType = .m4a
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { cont.resume() }
            }
            if exporter.status != .completed { throw EditError.exportFailed }
        }
        return (out, removed)
    }

    // MARK: - 章节检测（长静音 = 章节边界）
    /// 返回章节起始时间点（秒），开头恒为 0
    static func detectChapters(url: URL, minChapter: Double = 3.0, thresholdDB: Float = -45) -> [Double] {
        guard let ranges = silentRanges(url: url, thresholdDB: thresholdDB) else { return [] }
        var chapters: [Double] = [0]
        for (s, e) in ranges where e - s >= minChapter {
            chapters.append(e)
        }
        return chapters
    }

    // MARK: - 音质评分（信噪比 + 削波）
    static func analyzeQuality(url: URL) -> AudioQuality? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let sr = format.sampleRate
        guard sr > 0, file.length > 0 else { return nil }

        let chunk: AVAudioFrameCount = 4096
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }

        var rmsValues: [Float] = []
        var peak: Float = 0
        var read: AVAudioFramePosition = 0
        while read < file.length {
            let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), file.length - read))
            do { try file.read(into: buf, frameCount: n) } catch { break }
            let count = Int(buf.frameLength)
            guard count > 0, let data = buf.floatChannelData?[0] else { break }
            var sum: Float = 0
            var mx: Float = 0
            for i in 0..<count {
                let v = data[i]
                sum += v * v
                let a = abs(v)
                if a > mx { mx = a }
            }
            rmsValues.append(sqrtf(sum / Float(count)))
            if mx > peak { peak = mx }
            read += AVAudioFramePosition(count)
        }
        guard !rmsValues.isEmpty else { return nil }

        let sorted = rmsValues.sorted()
        let noiseIdx = max(0, Int(Double(sorted.count) * 0.1))
        let noise = sorted[noiseIdx]
        let signal = sorted.reduce(0, +) / Float(sorted.count)
        let snr = signal / max(noise, 1e-6)
        let snrDB = 20 * log10(Double(max(snr, 1e-6)))

        let clipping = peak >= 0.99
        let score = Int(min(100, max(30, snrDB * 1.5 + 15)))
        var hint = "音质良好"
        if clipping { hint = "存在削波（爆音），建议录音时降低输入音量" }
        else if snrDB < 20 { hint = "背景噪声较大，建议离麦更近或使用降噪" }
        else if snrDB < 35 { hint = "音质一般，可尝试「智能增强」" }

        return AudioQuality(score: score, snrDB: snrDB, clipping: clipping, hint: hint)
    }

    // MARK: - 智能增强（响度归一 + 自适应噪声门）
    static func enhanceAudio(url: URL) async throws -> URL {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        let pcmURL = tmp.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")

        guard let input = try? AVAudioFile(forReading: url) else { throw EditError.noAudio }
        let format = input.processingFormat
        let totalFrames = AVAudioFramePosition(input.length)
        guard totalFrames > 0 else { throw EditError.noAudio }

        // 第一遍：计算 RMS 与噪声底
        var rmsValues: [Float] = []
        do {
            let chunk: AVAudioFrameCount = 65536
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw EditError.noAudio }
            var read: AVAudioFramePosition = 0
            while read < totalFrames {
                let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), totalFrames - read))
                try input.read(into: buf, frameCount: n)
                if let d = buf.floatChannelData?[0], buf.frameLength > 0 {
                    var sum: Float = 0
                    for i in 0..<Int(buf.frameLength) { sum += d[i] * d[i] }
                    rmsValues.append(sqrtf(sum / Float(buf.frameLength)))
                }
                read += AVAudioFramePosition(buf.frameLength)
                if buf.frameLength == 0 { break }
            }
        }
        guard !rmsValues.isEmpty else { throw EditError.noAudio }

        let sorted = rmsValues.sorted()
        let noise = sorted[max(0, Int(Double(sorted.count) * 0.1))]
        let signal = sorted.reduce(0, +) / Float(sorted.count)
        let targetRMS: Float = 0.1            // ≈ -20 dBFS
        let gain: Float = signal > 0.0001 ? min(targetRMS / signal, 20.0) : 1.0
        let gate: Float = max(noise * 1.8, 0.0005)

        // 第二遍：增益 + 噪声门
        let out = try AVAudioFile(forWriting: pcmURL, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ])

        guard let inFile = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: inFile.processingFormat, frameCapacity: 65536) else {
            throw EditError.noAudio
        }
        let channels = Int(inFile.processingFormat.channelCount)
        var read: AVAudioFramePosition = 0
        while read < totalFrames {
            let n = AVAudioFrameCount(min(65536, totalFrames - read))
            try inFile.read(into: buf, frameCount: n)
            guard buf.frameLength > 0 else { break }
            if let chans = buf.floatChannelData {
                for ch in 0..<channels {
                    let p = chans[ch]
                    for i in 0..<Int(buf.frameLength) {
                        let v = p[i] * gain
                        p[i] = abs(v) < gate ? 0 : max(-1, min(1, v))
                    }
                }
            }
            try out.write(from: buf)
            read += AVAudioFramePosition(buf.frameLength)
        }

        // CAF → M4A
        let m4a = tmp.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
        let asset = AVURLAsset(url: pcmURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw EditError.exportFailed
        }
        if #available(macOS 15.0, iOS 18.0, *) {
            try await exporter.export(to: m4a, as: .m4a)
        } else {
            exporter.outputURL = m4a
            exporter.outputFileType = .m4a
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { cont.resume() }
            }
            if exporter.status != .completed { throw EditError.exportFailed }
        }
        try? fm.removeItem(at: pcmURL)
        return m4a
    }
}
