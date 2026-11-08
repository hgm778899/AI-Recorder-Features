import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 波形 + 字幕视频导出：把录音渲染成带波形动画与字幕的 MP4（含原音频）。
enum VideoExporter {

    struct Config {
        var width: Int = 1280
        var height: Int = 720
        var fps: Int = 30
    }

    /// 视频样式预设
    enum Style: String, CaseIterable, Identifiable {
        case dark, light, neon, ocean
        var id: String { rawValue }
        var title: String {
            switch self {
            case .dark: return String(localized: "深邃")
            case .light: return String(localized: "浅色")
            case .neon: return String(localized: "霓虹")
            case .ocean: return String(localized: "海洋")
            }
        }
        var bg: (CGColor, CGColor) {
            switch self {
            case .dark: return (CGColor(red: 0.10, green: 0.06, blue: 0.20, alpha: 1), CGColor(red: 0.05, green: 0.04, blue: 0.12, alpha: 1))
            case .light: return (CGColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1), CGColor(red: 0.85, green: 0.86, blue: 0.90, alpha: 1))
            case .neon: return (CGColor(red: 0.05, green: 0.0, blue: 0.12, alpha: 1), CGColor(red: 0.10, green: 0.0, blue: 0.20, alpha: 1))
            case .ocean: return (CGColor(red: 0.0, green: 0.15, blue: 0.25, alpha: 1), CGColor(red: 0.0, green: 0.08, blue: 0.15, alpha: 1))
            }
        }
        var text: CGColor {
            self == .light ? CGColor(gray: 0.1, alpha: 1) : CGColor(gray: 1, alpha: 0.92)
        }
        static var current: Style {
            get { Style(rawValue: UserDefaults.standard.string(forKey: "video.style") ?? "dark") ?? .dark }
            set { UserDefaults.standard.set(newValue.rawValue, forKey: "video.style") }
        }
    }

    static func export(url: URL,
                       bars: [Float],
                       segments: [TranscriptSegment],
                       title: String,
                       to outputURL: URL) async throws {
        let cfg = Config()
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = duration.seconds
        guard seconds > 0.05 else {
            throw NSError(domain: "VideoExporter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "音频太短，无法导出")])
        }

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        // 视频输入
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

        // 音频输入（转 AAC）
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

        // 音频读取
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

        // 逐帧渲染视频
        let totalFrames = Int(seconds * Double(cfg.fps))
        var frameIndex = 0
        while frameIndex < totalFrames {
            let t = Double(frameIndex) / Double(cfg.fps)
            while !videoInput.isReadyForMoreMediaData {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            if let pixel = makeFrame(t: t, bars: bars, segments: segments,
                                     title: title, cfg: cfg) {
                let pts = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(cfg.fps))
                adaptor.append(pixel, withPresentationTime: pts)
            }
            frameIndex += 1
        }
        videoInput.markAsFinished()

        // 音频（顺序写入，AVAssetWriter 会按时间戳整理）
        while true {
            while !audioInput.isReadyForMoreMediaData {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let sample = audioOutput.copyNextSampleBuffer() else { break }
            audioInput.append(sample)
        }
        audioInput.markAsFinished()

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "VideoExporter", code: 4,
                                          userInfo: [NSLocalizedDescriptionKey: String(localized: "视频写入失败")])
        }
    }

    // MARK: - 帧渲染
    private static func makeFrame(t: Double,
                                  bars: [Float],
                                  segments: [TranscriptSegment],
                                  title: String,
                                  cfg: Config) -> CVPixelBuffer? {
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

        // 背景渐变（按样式）
        let style = Style.current
        let colors = [style.bg.0, style.bg.1] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: h), options: [])
        }

        // 波形
        if !bars.isEmpty {
            let count = bars.count
            let slot = w / CGFloat(count)
            let barW = max(2.0, slot * 0.55)
            let midY = h * 0.42
            let maxH = h * 0.46
            for (i, v) in bars.enumerated() {
                let x = CGFloat(i) * slot + (slot - barW) / 2
                let bh = max(3.0, CGFloat(min(1, max(0, v))) * maxH)
                let rect = CGRect(x: x, y: midY - bh / 2, width: barW, height: bh)
                let color = colorCGColor(waveColor(t: Double(min(1, v))))
                cg.setFillColor(color)
                cg.addPath(roundedPath(rect: rect, radius: barW / 2))
                cg.fillPath()
            }
        }

        // 标题（顶部）
        drawText(title, at: CGPoint(x: 40, y: h - 70), fontSize: 30, color: style.text, in: cg)

        // 字幕（底部）
        if let seg = currentSegment(at: t, segments: segments) {
            drawText(seg.text, at: CGPoint(x: 40, y: 60), fontSize: 32, color: style.text, in: cg)
        }

        return pixelBuffer
    }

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

    private static func drawText(_ text: String, at point: CGPoint, fontSize: CGFloat,
                                 color: CGColor = CGColor(gray: 1, alpha: 0.92), in cg: CGContext) {
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        guard let attr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attr)
        cg.textPosition = point
        CTLineDraw(line, cg)
    }
}
