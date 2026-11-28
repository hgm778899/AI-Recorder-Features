import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import CoreImage
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 波形 + 字幕视频导出：把录音渲染成带波形、说话人与字幕的 MP4（含原音频）。
enum VideoExporter {

    // MARK: - 输出格式

    enum Format: String, CaseIterable, Identifiable {
        case portrait, landscape

        var id: String { rawValue }

        var title: String {
            switch self {
            case .portrait: return String(localized: "竖版 9:16")
            case .landscape: return String(localized: "横版 16:9")
            }
        }

        var config: Config { Config(format: self) }

        static var current: Format {
            get { Format(rawValue: UserDefaults.standard.string(forKey: "video.format") ?? "") ?? .portrait }
            set { UserDefaults.standard.set(newValue.rawValue, forKey: "video.format") }
        }
    }

    /// 封面尺寸：与视频格式分开，方图只用于封面
    enum CoverFormat: String, CaseIterable, Identifiable {
        case portrait, landscape, square

        var id: String { rawValue }

        var title: String {
            switch self {
            case .portrait: return String(localized: "竖版 9:16")
            case .landscape: return String(localized: "横版 16:9")
            case .square: return String(localized: "方图 1:1")
            }
        }

        var fileSuffix: String {
            switch self {
            case .portrait: return "9x16"
            case .landscape: return "16x9"
            case .square: return "1x1"
            }
        }

        var config: Config {
            switch self {
            case .portrait: return Config(width: 1080, height: 1920)
            case .landscape: return Config(width: 1280, height: 720)
            case .square: return Config(width: 1080, height: 1080)
            }
        }

        static func from(video: Format) -> CoverFormat {
            video == .portrait ? .portrait : .landscape
        }
    }

    struct Config {
        var width: Int
        var height: Int
        var fps: Int

        init(format: Format) {
            switch format {
            case .portrait:
                width = 1080
                height = 1920
                fps = 24
            case .landscape:
                width = 1280
                height = 720
                fps = 30
            }
        }

        init(width: Int, height: Int, fps: Int = 24) {
            self.width = width
            self.height = height
            self.fps = fps
        }

        var isPortrait: Bool { height > width }
        var isSquare: Bool { width == height }
    }

    // MARK: - 样式

    enum Style: String, CaseIterable, Identifiable {
        case graphite, paper, dark, light, neon, ocean

        var id: String { rawValue }

        var title: String {
            switch self {
            case .graphite: return String(localized: "石墨")
            case .paper: return String(localized: "纸白")
            case .dark: return String(localized: "深邃")
            case .light: return String(localized: "浅色")
            case .neon: return String(localized: "霓虹")
            case .ocean: return String(localized: "海洋")
            }
        }

        var bg: (CGColor, CGColor) {
            switch self {
            case .graphite:
                return (CGColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1),
                        CGColor(red: 0.045, green: 0.045, blue: 0.052, alpha: 1))
            case .paper:
                return (CGColor(red: 0.975, green: 0.975, blue: 0.98, alpha: 1),
                        CGColor(red: 0.90, green: 0.90, blue: 0.925, alpha: 1))
            case .dark:
                return (CGColor(red: 0.10, green: 0.06, blue: 0.20, alpha: 1),
                        CGColor(red: 0.05, green: 0.04, blue: 0.12, alpha: 1))
            case .light:
                return (CGColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1),
                        CGColor(red: 0.85, green: 0.86, blue: 0.90, alpha: 1))
            case .neon:
                return (CGColor(red: 0.05, green: 0.0, blue: 0.12, alpha: 1),
                        CGColor(red: 0.10, green: 0.0, blue: 0.20, alpha: 1))
            case .ocean:
                return (CGColor(red: 0.0, green: 0.15, blue: 0.25, alpha: 1),
                        CGColor(red: 0.0, green: 0.08, blue: 0.15, alpha: 1))
            }
        }

        var isLight: Bool { self == .paper || self == .light }

        var text: CGColor {
            isLight ? CGColor(gray: 0.09, alpha: 1) : CGColor(gray: 1, alpha: 0.94)
        }

        var secondary: CGColor {
            isLight ? CGColor(gray: 0.09, alpha: 0.52) : CGColor(gray: 1, alpha: 0.58)
        }

        var mutedWave: CGColor {
            isLight ? CGColor(gray: 0.09, alpha: 0.14) : CGColor(gray: 1, alpha: 0.16)
        }

        static var current: Style {
            get { Style(rawValue: UserDefaults.standard.string(forKey: "video.style") ?? "") ?? .graphite }
            set { UserDefaults.standard.set(newValue.rawValue, forKey: "video.style") }
        }
    }

    // MARK: - 导出

    static func export(url: URL,
                       bars: [Float],
                       segments: [TranscriptSegment],
                       title: String,
                       subtitle: String? = nil,
                       includeIntro: Bool = true,
                       includeOutro: Bool = true,
                       format: Format = .current,
                       style: Style = .current,
                       accent: Color = Color(red: 0.95, green: 0.27, blue: 0.52),
                       progress: ((Double) -> Void)? = nil,
                       to outputURL: URL) async throws {
        let cfg = format.config
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = duration.seconds
        guard seconds > 0.05 else {
            throw NSError(domain: "VideoExporter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "音频太短，无法导出")])
        }

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: cfg.width,
            AVVideoHeightKey: cfg.height
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: cfg.width,
                kCVPixelBufferHeightKey as String: cfg.height
            ]
        )
        writer.add(videoInput)

        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128000
        ])
        writer.add(audioInput)

        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "VideoExporter", code: 2,
                                          userInfo: [NSLocalizedDescriptionKey: String(localized: "无法开始写视频")])
        }
        writer.startSession(atSourceTime: .zero)

        guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
            throw NSError(domain: "VideoExporter", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "没有音频轨道")])
        }
        let audioReader = try AVAssetReader(asset: asset)
        let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 2
        ])
        audioReader.add(audioOutput)
        audioReader.startReading()

        let accentCG = colorCGColor(accent)
        let introSeconds = includeIntro ? 1.6 : 0
        let outroSeconds = includeOutro ? 1.2 : 0
        let totalSeconds = introSeconds + seconds + outroSeconds
        let totalFrames = max(1, Int(totalSeconds * Double(cfg.fps)))
        let introOffset = CMTime(seconds: introSeconds, preferredTimescale: 600)
        let meta = subtitle ?? "\(formatDuration(seconds)) · \(String(localized: "本地优先"))"
        progress?(0)

        // 音视频必须并发写入：只写视频会让 AVAssetWriter 的缓冲在约 1 秒后等音频而卡住。
        let audioWriting = Task { () throws -> Void in
            while true {
                while !audioInput.isReadyForMoreMediaData {
                    if writer.status == .failed {
                        throw writer.error ?? NSError(domain: "VideoExporter", code: 5,
                                                      userInfo: [NSLocalizedDescriptionKey: String(localized: "视频写入失败")])
                    }
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
                guard let sample = audioOutput.copyNextSampleBuffer() else { break }
                if introSeconds > 0 {
                    // 把音频整体后移，让片头卡期间保持静音
                    var timing = CMSampleTimingInfo(
                        duration: CMSampleBufferGetDuration(sample),
                        presentationTimeStamp: CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sample), introOffset),
                        decodeTimeStamp: .invalid
                    )
                    var retimed: CMSampleBuffer?
                    CMSampleBufferCreateCopyWithNewTiming(
                        allocator: kCFAllocatorDefault,
                        sampleBuffer: sample,
                        sampleTimingEntryCount: 1,
                        sampleTimingArray: &timing,
                        sampleBufferOut: &retimed
                    )
                    audioInput.append(retimed ?? sample)
                } else {
                    audioInput.append(sample)
                }
            }
            audioInput.markAsFinished()
        }

        for frameIndex in 0..<totalFrames {
            let t = Double(frameIndex) / Double(cfg.fps)
            while !videoInput.isReadyForMoreMediaData {
                if writer.status == .failed {
                    throw writer.error ?? NSError(domain: "VideoExporter", code: 5,
                                                  userInfo: [NSLocalizedDescriptionKey: String(localized: "视频写入失败")])
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }

            let pixel: CVPixelBuffer?
            if t < introSeconds {
                pixel = makeIntroFrame(t: t, duration: introSeconds, title: title, subtitle: meta,
                                       cfg: cfg, style: style, accent: accentCG)
            } else if t < introSeconds + seconds {
                pixel = makeFrame(t: t - introSeconds, duration: seconds, bars: bars,
                                  segments: segments, title: title,
                                  cfg: cfg, style: style, accent: accentCG)
            } else {
                pixel = makeOutroFrame(t: t - introSeconds - seconds, duration: outroSeconds,
                                       title: title, cfg: cfg, style: style, accent: accentCG)
            }

            if let pixel {
                let pts = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(cfg.fps))
                if !adaptor.append(pixel, withPresentationTime: pts) {
                    throw writer.error ?? NSError(domain: "VideoExporter", code: 6,
                                                  userInfo: [NSLocalizedDescriptionKey: String(localized: "视频写入失败")])
                }
            }
            if frameIndex % 6 == 0 {
                progress?(Double(frameIndex) / Double(totalFrames))
            }
        }
        videoInput.markAsFinished()
        try await audioWriting.value
        if audioReader.status == .failed {
            throw audioReader.error ?? NSError(domain: "VideoExporter", code: 7,
                                               userInfo: [NSLocalizedDescriptionKey: String(localized: "视频写入失败")])
        }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "VideoExporter", code: 4,
                                          userInfo: [NSLocalizedDescriptionKey: String(localized: "视频写入失败")])
        }
        progress?(1)
    }

    // MARK: - 帧渲染

    private static func makeFrame(t: Double,
                                  duration: Double,
                                  bars: [Float],
                                  segments: [TranscriptSegment],
                                  title: String,
                                  cfg: Config,
                                  style: Style,
                                  accent: CGColor) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, cfg.width, cfg.height,
                            kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pixelBuffer)
        guard let pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let cg = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer),
                                 width: cfg.width, height: cfg.height,
                                 bitsPerComponent: 8,
                                 bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }

        let w = CGFloat(cfg.width)
        let h = CGFloat(cfg.height)
        let margin: CGFloat = cfg.isPortrait ? 76 : 64
        let contentW = w - margin * 2
        let progress = duration > 0 ? CGFloat(min(1, max(0, t / duration))) : 0

        // 背景
        let colors = [style.bg.0, style.bg.1] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: h), options: [])
        }

        // 顶部品牌标识
        let labelSize: CGFloat = cfg.isPortrait ? 22 : 16
        let labelY = h - (cfg.isPortrait ? 108 : 58)
        cg.setFillColor(accent)
        cg.fillEllipse(in: CGRect(x: margin, y: labelY + labelSize * 0.28,
                                  width: labelSize * 0.36, height: labelSize * 0.36))
        drawText("AI录音", at: CGPoint(x: margin + labelSize * 0.75, y: labelY),
                 fontSize: labelSize, color: accent, weight: "HelveticaNeue-Bold", in: cg)

        // 标题
        let titleSize: CGFloat = cfg.isPortrait ? 44 : 32
        let titleTop = h - (cfg.isPortrait ? 150 : 92)
        let titleHeight = drawWrapped(title, x: margin, top: titleTop, width: contentW,
                                      fontSize: titleSize, color: style.text,
                                      weight: "HelveticaNeue-Bold", maxLines: 2,
                                      lineSpacing: 5, in: cg)

        // 时长 / 本地优先
        let metaSize: CGFloat = cfg.isPortrait ? 18 : 13
        drawText("\(formatDuration(duration)) · \(String(localized: "本地优先"))",
                 at: CGPoint(x: margin, y: titleTop - titleHeight - 14),
                 fontSize: metaSize, color: style.secondary,
                 weight: "HelveticaNeue-Medium", in: cg)

        // 波形
        let waveMidY = cfg.isPortrait ? h * 0.57 : h * 0.52
        let waveH = cfg.isPortrait ? h * 0.20 : h * 0.40
        cg.setFillColor(style.mutedWave)
        cg.fill(CGRect(x: margin, y: waveMidY - 0.5, width: contentW, height: 1))

        let wave = bars.isEmpty
            ? (0..<96).map { i in Float(0.22 + 0.78 * abs(sin(Double(i) * 0.27))) }
            : bars
        if !wave.isEmpty {
            let count = wave.count
            let slot = contentW / CGFloat(count)
            let barW = max(3.0, slot * 0.55)
            for (i, v) in wave.enumerated() {
                let x = margin + CGFloat(i) * slot + (slot - barW) / 2
                let bh = max(4.0, CGFloat(min(1, max(0, v))) * waveH)
                let rect = CGRect(x: x, y: waveMidY - bh / 2, width: barW, height: bh)
                let played = Double(i) / Double(max(1, count - 1)) <= Double(progress)
                cg.setFillColor(played ? accent : style.mutedWave)
                cg.addPath(roundedPath(rect: rect, radius: barW / 2))
                cg.fillPath()
            }
        }

        // 播放头
        let playX = margin + contentW * progress
        cg.setFillColor(accent)
        cg.fill(CGRect(x: playX - 1, y: waveMidY - waveH / 2 - 18,
                       width: 2, height: waveH + 36))

        // 字幕
        if let seg = currentSegment(at: t, segments: segments) {
            let captionSize: CGFloat = cfg.isPortrait ? 46 : 32
            let bottomY: CGFloat = cfg.isPortrait ? 320 : 96
            let maxLines = cfg.isPortrait ? 3 : 2
            let attr = attributed(seg.text, fontName: "HelveticaNeue-Bold", size: captionSize,
                                  color: style.text, lineSpacing: 8, maxLines: maxLines)
            if let attr {
                let maxHeight = captionSize * CGFloat(maxLines) * 1.7
                let capHeight = measureWrapped(attr, width: contentW, maxHeight: maxHeight)
                let capTop = bottomY + capHeight
                drawWrapped(attr, x: margin, top: capTop, width: contentW, height: capHeight, in: cg)

                if let speaker = seg.speaker, !speaker.isEmpty {
                    drawText(speaker, at: CGPoint(x: margin, y: capTop + (cfg.isPortrait ? 22 : 16)),
                             fontSize: cfg.isPortrait ? 23 : 16,
                             color: accent, weight: "HelveticaNeue-Bold", in: cg)
                }
            }
        }

        // 进度条
        let barY: CGFloat = cfg.isPortrait ? 132 : 40
        let barH: CGFloat = cfg.isPortrait ? 6 : 5
        cg.setFillColor(style.mutedWave)
        cg.addPath(roundedPath(rect: CGRect(x: margin, y: barY, width: contentW, height: barH),
                               radius: barH / 2))
        cg.fillPath()
        if progress > 0 {
            cg.setFillColor(accent)
            cg.addPath(roundedPath(rect: CGRect(x: margin, y: barY,
                                                width: max(barH, contentW * progress), height: barH),
                                   radius: barH / 2))
            cg.fillPath()
        }

        // 水印与时间码
        let footSize: CGFloat = cfg.isPortrait ? 16 : 12
        let footY: CGFloat = cfg.isPortrait ? 88 : 14
        drawText("AI录音 · \(String(localized: "本地优先"))",
                 at: CGPoint(x: margin, y: footY), fontSize: footSize,
                 color: style.secondary, weight: "HelveticaNeue-Medium", in: cg)
        drawTextRight("\(formatDuration(t)) / \(formatDuration(duration))",
                      rightX: w - margin, y: footY, fontSize: footSize,
                      color: style.secondary, weight: "HelveticaNeue-Medium", in: cg)

        return pixelBuffer
    }

    // MARK: - 封面

    /// 把片头标题卡渲染成一张 PNG 用的封面图（竖版/横版跟随视频格式）。
    static func coverImage(title: String,
                           subtitle: String,
                           coverFormat: CoverFormat = .portrait,
                           style: Style = .current,
                           accent: Color = Color(red: 0.95, green: 0.27, blue: 0.52)) -> CGImage? {
        let cfg = coverFormat.config
        let introDuration = 1.6
        guard let pixel = makeIntroFrame(t: introDuration / 2,
                                         duration: introDuration,
                                         title: title,
                                         subtitle: subtitle,
                                         cfg: cfg,
                                         style: style,
                                         accent: colorCGColor(accent)) else {
            return nil
        }
        let image = CIImage(cvPixelBuffer: pixel)
        return CIContext(options: nil).createCGImage(image, from: image.extent)
    }

    // MARK: - 片头 / 片尾

    private static func withFrame(_ cfg: Config,
                                  _ draw: (CGContext, CGFloat, CGFloat) -> Void) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, cfg.width, cfg.height,
                            kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pixelBuffer)
        guard let pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let cg = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer),
                                 width: cfg.width, height: cfg.height,
                                 bitsPerComponent: 8,
                                 bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        draw(cg, CGFloat(cfg.width), CGFloat(cfg.height))
        return pixelBuffer
    }

    private static func drawBackground(_ cg: CGContext, w: CGFloat, h: CGFloat, style: Style) {
        let colors = [style.bg.0, style.bg.1] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: colors, locations: [0, 1]) {
            cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0),
                                  end: CGPoint(x: 0, y: h), options: [])
        }
    }

    private static func fadeAlpha(_ t: Double, _ duration: Double) -> CGFloat {
        guard duration > 0 else { return 1 }
        let fade = 0.32
        let fadeIn = min(1, max(0, t / fade))
        let fadeOut = min(1, max(0, (duration - t) / fade))
        return CGFloat(min(fadeIn, fadeOut))
    }

    private static func makeIntroFrame(t: Double, duration: Double,
                                       title: String, subtitle: String,
                                       cfg: Config, style: Style,
                                       accent: CGColor) -> CVPixelBuffer? {
        withFrame(cfg) { cg, w, h in
            drawBackground(cg, w: w, h: h, style: style)
            let alpha = fadeAlpha(t, duration)
            cg.saveGState()
            cg.setAlpha(alpha)

            let isSquare = cfg.isSquare
            drawTextCentered("AI录音", centerX: w / 2,
                             y: h * (cfg.isPortrait ? 0.78 : 0.74),
                             fontSize: cfg.isPortrait ? 24 : (isSquare ? 22 : 17),
                             color: accent, weight: "HelveticaNeue-Bold", in: cg)

            cg.setFillColor(accent)
            cg.fill(CGRect(x: w / 2 - 30, y: h * (cfg.isPortrait ? 0.735 : 0.69),
                           width: 60, height: 4))

            let titleFont: CGFloat = cfg.isPortrait ? 64 : (isSquare ? 58 : 44)
            let side: CGFloat = cfg.isPortrait ? 110 : (isSquare ? 100 : 90)
            let titleWidth = w - side * 2
            let titleTop = h * (cfg.isPortrait ? 0.63 : 0.61)
            let titleHeight = drawWrapped(title, x: side, top: titleTop, width: titleWidth,
                                          fontSize: titleFont, color: style.text,
                                          weight: "HelveticaNeue-Bold", maxLines: 3,
                                          lineSpacing: 10, alignment: .center, in: cg)

            drawTextCentered(subtitle, centerX: w / 2,
                             y: titleTop - titleHeight - 42,
                             fontSize: cfg.isPortrait ? 20 : (isSquare ? 18 : 14),
                             color: style.secondary,
                             weight: "HelveticaNeue-Medium", in: cg)

            drawTextCentered("本地优先 · 仅存本机", centerX: w / 2,
                             y: h * (cfg.isPortrait ? 0.13 : (isSquare ? 0.14 : 0.12)),
                             fontSize: cfg.isPortrait ? 17 : (isSquare ? 16 : 12),
                             color: style.secondary,
                             weight: "HelveticaNeue-Medium", in: cg)
            cg.restoreGState()
        }
    }

    private static func makeOutroFrame(t: Double, duration: Double,
                                       title: String, cfg: Config, style: Style,
                                       accent: CGColor) -> CVPixelBuffer? {
        withFrame(cfg) { cg, w, h in
            drawBackground(cg, w: w, h: h, style: style)
            let alpha = fadeAlpha(t, duration)
            cg.saveGState()
            cg.setAlpha(alpha)

            // 品牌波形图标
            let barW: CGFloat = cfg.isPortrait ? 10 : 7
            let gap: CGFloat = cfg.isPortrait ? 10 : 7
            let heights: [CGFloat] = [0.5, 0.85, 1.0, 0.7, 0.45]
            let base = h * (cfg.isPortrait ? 0.58 : 0.56)
            let maxH = h * (cfg.isPortrait ? 0.10 : 0.13)
            let totalW = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
            var x = w / 2 - totalW / 2
            for value in heights {
                let bh = max(4, value * maxH)
                cg.setFillColor(accent)
                cg.addPath(roundedPath(rect: CGRect(x: x, y: base - bh / 2,
                                                    width: barW, height: bh),
                                       radius: barW / 2))
                cg.fillPath()
                x += barW + gap
            }

            drawTextCentered("AI录音", centerX: w / 2,
                             y: h * (cfg.isPortrait ? 0.48 : 0.44),
                             fontSize: cfg.isPortrait ? 46 : 34,
                             color: style.text, weight: "HelveticaNeue-Bold", in: cg)

            drawTextCentered("本地优先 · 仅存本机", centerX: w / 2,
                             y: h * (cfg.isPortrait ? 0.42 : 0.37),
                             fontSize: cfg.isPortrait ? 19 : 13,
                             color: style.secondary,
                             weight: "HelveticaNeue-Medium", in: cg)

            if !title.isEmpty {
                drawTextCentered(title, centerX: w / 2,
                                 y: h * (cfg.isPortrait ? 0.34 : 0.30),
                                 fontSize: cfg.isPortrait ? 15 : 11,
                                 color: style.secondary,
                                 weight: "HelveticaNeue-Medium", in: cg)
            }

            drawTextCentered("由 AI录音 生成", centerX: w / 2,
                             y: h * (cfg.isPortrait ? 0.12 : 0.10),
                             fontSize: cfg.isPortrait ? 15 : 11,
                             color: style.secondary,
                             weight: "HelveticaNeue-Medium", in: cg)
            cg.restoreGState()
        }
    }

    private static func drawTextCentered(_ text: String, centerX: CGFloat, y: CGFloat,
                                         fontSize: CGFloat, color: CGColor, weight: String,
                                         in cg: CGContext) {
        let font = CTFontCreateWithName(resolvedFontName(text, preferred: weight) as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        guard let attr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, nil, nil))
        cg.textPosition = CGPoint(x: centerX - width / 2, y: y)
        CTLineDraw(line, cg)
    }

    // MARK: - CoreText

    /// 含中日韩文字时切到 PingFang SC：Helvetica 没有这些字形，
    /// 回退字体的实际行宽与测量结果不一致，会把长字幕裁掉。
    private static func resolvedFontName(_ text: String, preferred: String) -> String {
        let hasCJK = text.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
        }
        guard hasCJK else { return preferred }
        return preferred.contains("Medium") || preferred.contains("Regular")
            ? "PingFangSC-Regular"
            : "PingFangSC-Semibold"
    }

    private static func attributed(_ text: String, fontName: String, size: CGFloat,
                                   color: CGColor, lineSpacing: CGFloat,
                                   maxLines _: Int,
                                   alignment: CTTextAlignment = .left) -> NSAttributedString? {
        let font = CTFontCreateWithName(resolvedFontName(text, preferred: fontName) as CFString, size, nil)
        var alignmentValue = alignment
        var spacing = lineSpacing
        var breakMode = CTLineBreakMode.byWordWrapping
        let settings: [CTParagraphStyleSetting] = withUnsafeMutablePointer(to: &alignmentValue) { aPtr in
            withUnsafeMutablePointer(to: &spacing) { sPtr in
                withUnsafeMutablePointer(to: &breakMode) { bPtr in
                    [
                        CTParagraphStyleSetting(spec: .alignment,
                                                valueSize: MemoryLayout<CTTextAlignment>.size,
                                                value: aPtr),
                        CTParagraphStyleSetting(spec: .lineSpacingAdjustment,
                                                valueSize: MemoryLayout<CGFloat>.size,
                                                value: sPtr),
                        CTParagraphStyleSetting(spec: .lineBreakMode,
                                                valueSize: MemoryLayout<CTLineBreakMode>.size,
                                                value: bPtr),
                    ]
                }
            }
        }
        let paragraph = CTParagraphStyleCreate(settings, settings.count)
        return NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph
        ])
    }

    private static func measureWrapped(_ attr: NSAttributedString, width: CGFloat,
                                       maxHeight: CGFloat) -> CGFloat {
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: width, height: maxHeight), nil
        )
        return min(maxHeight, ceil(size.height))
    }

    @discardableResult
    private static func drawWrapped(_ text: String, x: CGFloat, top: CGFloat, width: CGFloat,
                                    fontSize: CGFloat, color: CGColor, weight: String,
                                    maxLines: Int, lineSpacing: CGFloat,
                                    alignment: CTTextAlignment = .left,
                                    in cg: CGContext) -> CGFloat {
        guard let attr = attributed(text, fontName: weight, size: fontSize,
                                    color: color, lineSpacing: lineSpacing, maxLines: maxLines,
                                    alignment: alignment) else {
            return 0
        }
        let maxHeight = fontSize * CGFloat(maxLines) * 1.65
        let height = measureWrapped(attr, width: width, maxHeight: maxHeight)
        drawWrapped(attr, x: x, top: top, width: width, height: height, in: cg)
        return height
    }

    private static func drawWrapped(_ attr: NSAttributedString, x: CGFloat, top: CGFloat,
                                    width: CGFloat, height: CGFloat, in cg: CGContext) {
        guard height > 0 else { return }
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let rect = CGRect(x: x, y: top - height, width: width, height: height)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, cg)
    }

    private static func drawText(_ text: String, at point: CGPoint, fontSize: CGFloat,
                                 color: CGColor = CGColor(gray: 1, alpha: 0.92),
                                 weight: String = "HelveticaNeue-Bold",
                                 in cg: CGContext) {
        let font = CTFontCreateWithName(resolvedFontName(text, preferred: weight) as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        guard let attr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attr)
        cg.textPosition = point
        CTLineDraw(line, cg)
    }

    private static func drawTextRight(_ text: String, rightX: CGFloat, y: CGFloat,
                                      fontSize: CGFloat, color: CGColor, weight: String,
                                      in cg: CGContext) {
        let font = CTFontCreateWithName(resolvedFontName(text, preferred: weight) as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        guard let attr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, nil, nil))
        cg.textPosition = CGPoint(x: rightX - width, y: y)
        CTLineDraw(line, cg)
    }

    // MARK: - 工具

    private static func roundedPath(rect: CGRect, radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private static func colorCGColor(_ c: Color) -> CGColor {
        #if os(macOS)
        return NSColor(c).cgColor
        #else
        return UIColor(c).cgColor
        #endif
    }

    private static func currentSegment(at t: Double, segments: [TranscriptSegment]) -> TranscriptSegment? {
        guard !segments.isEmpty else { return nil }
        var current: TranscriptSegment? = nil
        for seg in segments {
            if seg.time <= t + 0.1 { current = seg } else { break }
        }
        return current
    }
}
