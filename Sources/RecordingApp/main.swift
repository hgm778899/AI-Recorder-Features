import AppKit
import SwiftUI
import Foundation
import AVFoundation

/// 线程安全的「一次性完成」标志：供自检脚本在 Task 与主循环之间同步。
///
/// 原实现用局部 `var done` 跨 Task 闭包与主循环读写，既有数据竞争
/// （Swift 6 严格并发下直接报错），也存在内存可见性问题。
final class CompletionFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    /// 标记完成，返回是否为首次标记
    @discardableResult
    func finish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }
}

// MARK: - 开发用：离屏渲染界面预览
// 用法: RecordingApp --render-preview [输出路径] [root|recorder|list]
@MainActor
func renderPreviewIfRequested() -> Bool {
    guard CommandLine.arguments.contains("--render-preview") else { return false }

    let outPath: String
    if let i = CommandLine.arguments.firstIndex(of: "--render-preview"),
       i + 1 < CommandLine.arguments.count,
       !CommandLine.arguments[i + 1].hasPrefix("--") {
        outPath = CommandLine.arguments[i + 1]
    } else {
        outPath = "/tmp/ui_preview.png"
    }

    let variant: String
    if let i = CommandLine.arguments.firstIndex(of: "--render-preview"),
       i + 2 < CommandLine.arguments.count,
       !CommandLine.arguments[i + 2].hasPrefix("--") {
        variant = CommandLine.arguments[i + 2]
    } else {
        variant = "root"
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    let recorder = AudioRecorder()
    let store = RecordingStore()
    let systemAudio = SystemAudioRecorder()

    var base: AnyView
    // 注意：ImageRenderer（离屏预览）与原生 Liquid Glass 材质组合时，
    // 重页面（设置/播放）会挂起 —— 这只是开发预览工具的限制，实机正常。
    // 这两页请用实机截图验证（--demo-settings / --demo-player 启动参数）。
    let heavyVariants = ["settings", "player"]
    if heavyVariants.contains(variant) {
        print("PREVIEW_SKIP \(variant) (需实机验证：--demo-\(variant))")
        return true
    }
    switch variant {
    case "recorder":
        base = AnyView(RecorderView().environmentObject(recorder).environmentObject(store).environmentObject(systemAudio))
    case "list":
        base = AnyView(RecordingsListView().environmentObject(recorder).environmentObject(store).environmentObject(systemAudio))
    case "settings":
        base = AnyView(SettingsView().environmentObject(recorder).environmentObject(store))
    case "player":
        // 造一条假录音用于离屏渲染播放页
        base = AnyView(PlayerView(recording: DemoData.recording())
            .environmentObject(store).environmentObject(recorder))
    case "scenes":
        // 场景预设管理页
        base = AnyView(ScenePresetManagerView())
    default:
        base = AnyView(RootView().environmentObject(recorder).environmentObject(store).environmentObject(systemAudio))
    }

    let content = base
        .preferredColorScheme(Theme.shared.preferredScheme)
        .tint(Theme.shared.accent)
        .frame(width: 620, height: 786)

    let renderer = ImageRenderer(content: content)
    renderer.scale = 2.0

    // 看门狗：ImageRenderer 与原生 Liquid Glass 组合在部分重页面可能挂起，超时安全退出
    let watchdog = DispatchWorkItem {
        print("PREVIEW_TIMEOUT \(variant)")
        exit(2)
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 40, execute: watchdog)
    defer { watchdog.cancel() }

    if let image = renderer.nsImage,
       let tiff = image.tiffRepresentation,
       let rep = NSBitmapImageRep(data: tiff),
       let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: outPath))
        print("PREVIEW_OK \(outPath) \(png.count) bytes")
    } else {
        print("PREVIEW_RENDER_FAIL")
    }
    return true
}

// MARK: - 开发用：真实窗口快照（会短暂显示窗口）
@MainActor
final class SnapshotDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let outPath: String
    let variant: String

    init(outPath: String, variant: String) {
        self.outPath = outPath
        self.variant = variant
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let recorder = AudioRecorder()
        let store = RecordingStore()
        let systemAudio = SystemAudioRecorder()

        // 快照预览：--seed 灌入带标签/转写的演示录音，用于检查有数据时的排版
        if CommandLine.arguments.contains("--seed") {
            var items: [RecordingStore.Recording] = []
            let tags = [["方言识别", "产品评审"], ["方言识别"], ["转写准确率"], ["客户沟通"]]
            for i in 0..<12 {
                var rec = DemoData.recording()
                rec.title = ["产品评审会议记录", "方言词库讨论", "转写准确率复盘", "客户沟通纪要"][i % 4]
                rec.createdAt = Date().addingTimeInterval(-Double(i) * 86_400 * 1.4)
                rec.tags = tags[i % 4]
                rec.pinned = false
                items.append(rec)
            }
            // 手动排序快照：顺序与时间不同，便于检查拖拽态排版
            if variant == "manual-list" {
                let order = [3, 0, 7, 1, 9, 2, 11, 4, 8, 5, 10, 6]
                for (idx, pos) in order.enumerated() where pos < items.count {
                    items[pos].manualOrder = idx
                }
                UserDefaults.standard.set("manual", forKey: "list.sortOrder")
            }
            store.recordings = items
            // 生成缩略图，便于检查预览栏波形排版
            for rec in items {
                let bars = (0..<96).map { i -> Float in
                    let t = Double(i) / 96.0
                    let wave = sin(t * .pi * 6) * 0.5 + 0.5
                    let envelope = sin(t * .pi)
                    return Float(max(0.08, wave * envelope * 0.95))
                }
                store.thumbnails[rec.id] = bars
            }
        }

        let base: AnyView
        switch variant {
        case "list", "manual-list":
            base = AnyView(RecordingsListView().environmentObject(recorder).environmentObject(store).environmentObject(systemAudio))
        case "player":
            if let first = store.recordings.first {
                base = AnyView(PlayerView(recording: first).environmentObject(store).environmentObject(systemAudio))
            } else {
                base = AnyView(RootView().environmentObject(recorder).environmentObject(store).environmentObject(systemAudio))
            }
        case "demo-player":
            base = AnyView(PlayerView(recording: DemoData.recording())
                .environmentObject(store).environmentObject(recorder).environmentObject(systemAudio))
        case "stats-card":
            store.recordings = (0..<12).map { i -> RecordingStore.Recording in
                var rec = DemoData.recording()
                rec.title = "示例录音 \(i + 1)"
                rec.createdAt = Date().addingTimeInterval(-Double(i) * 86_400)
                rec.tags = [["方言识别", "产品评审"], ["方言识别"], ["转写准确率"], ["客户沟通"]][i % 4]
                return rec
            }
            base = AnyView(MacStatsExportCard(recordings: store.recordings,
                                              rangeDays: 30,
                                              trendMode: "count",
                                              isLight: true,
                                              accent: Theme.shared.accent))
        case "demo-multiwindow":
            store.recordings = (0..<3).map { _ in DemoData.recording() }
            base = AnyView(RootView().environmentObject(recorder).environmentObject(store).environmentObject(systemAudio))
            // 等主窗口就绪后再开播放窗口
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                for rec in store.recordings.prefix(2) {
                    PlayerWindowManager.shared.open(recording: rec, store: store)
                }
            }
        case "demo-recorder":
            store.recordings = (0..<3).map { _ in DemoData.recording() }
            // 预览实时转写侧栏：伪造录音中状态与字幕内容
            if CommandLine.arguments.contains("--demo-live") {
                recorder.isRecording = true
                recorder.durationSeconds = 132
                recorder.markerItems = [RecordingMarker(time: 12, name: "重点", group: "重点", colorIndex: 0)]
            }
            base = AnyView(RecorderView()
                .environmentObject(recorder).environmentObject(store).environmentObject(systemAudio))
        default:
            base = AnyView(RootView().environmentObject(recorder).environmentObject(store).environmentObject(systemAudio))
        }

        let content = base
            .preferredColorScheme(Theme.shared.preferredScheme)
            .tint(Theme.shared.accent)

        let snapshotSize = variant == "stats-card"
            ? NSSize(width: 900, height: 760)
            : NSSize(width: 1080, height: 760)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: snapshotSize.width, height: snapshotSize.height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "AI录音"
        window.isRestorable = false
        window.contentView = NSHostingView(rootView: content)
        window.center()
        window.makeKeyAndOrderFront(nil)

        // 等 SwiftUI 完成布局与首帧绘制
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            self.snapshot()
            exit(0)
        }
    }

    private func snapshot() {
        window.displayIfNeeded()
        guard let view = window.contentView else { print("SNAPSHOT_NO_VIEW"); return }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            print("SNAPSHOT_NO_REP"); return
        }
        view.cacheDisplay(in: bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: outPath))
            print("SNAPSHOT_OK \(outPath) \(png.count) bytes")
        } else {
            print("SNAPSHOT_PNG_FAIL")
        }
    }
}

// MARK: - 开发用：录音自检
// 用法: RecordingApp --test-recording
@MainActor
func runRecordingSelfTest() -> Bool {
    guard CommandLine.arguments.contains("--test-recording") else { return false }

    let status = AVCaptureDevice.authorizationStatus(for: .audio)
    print("AUTH_STATUS=\(status.rawValue)")   // 0 未决定 / 1 受限 / 2 拒绝 / 3 已授权

    let devices = AudioRecorder.discoverDevices()
    print("DEVICE_COUNT=\(devices.count)")
    for d in devices { print("  - \(d.localizedName)") }

    guard status == .authorized else {
        print("SKIP=需要先在界面上允许麦克风权限")
        return true
    }
    guard let device = devices.first(where: {
        $0.localizedName.contains("麦克风") || $0.localizedName.lowercased().contains("microphone")
    }) ?? devices.first else {
        print("NO_DEVICE")
        return true
    }

    print("USING=\(device.localizedName)")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("selftest.caf")
    try? FileManager.default.removeItem(at: url)

    let recorder = AudioRecorder()
    let done = CompletionFlag()

    Task {
        do {
            try await recorder.start(device: device, to: url)
            print("STARTED")
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let saved = await recorder.stop()
            print("STOPPED=\(saved?.path ?? "nil")")
            if let saved {
                let attrs = try? FileManager.default.attributesOfItem(atPath: saved.path)
                print("SIZE=\(attrs?[.size] as? UInt64 ?? 0)")
                if let f = try? AVAudioFile(forReading: saved) {
                    let pf = f.processingFormat
                    print("SR=\(pf.sampleRate) CH=\(pf.channelCount) DUR=\(Double(f.length) / pf.sampleRate)")
                }
            }
        } catch {
            print("ERROR=\(error.localizedDescription)")
        }
        done.finish()
        exit(0)
    }

    while !done.isFinished {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    return true
}

// MARK: - 开发用：音频编辑自检
@MainActor
func runEditSelfTest() -> Bool {
    guard CommandLine.arguments.contains("--test-edit") else { return false }

    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let dir = base.appendingPathComponent("RecordingApp/Recordings")
    let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    guard let src = files.first(where: { $0.pathExtension.lowercased() == "m4a" }) else {
        print("NO_FILE")
        return true
    }
    print("SOURCE=\(src.lastPathComponent)")

    let done = CompletionFlag()
    Task {
        // 1) 静音检测
        let range = AudioEditor.detectVoiceRange(url: src)
        print("VOICE_RANGE=\(range.map { "(\($0.0), \($0.1))" } ?? "nil")")

        // 2) 裁剪 0~3 秒
        do {
            let trimmed = try await AudioEditor.trim(url: src, from: 0, to: 3)
            let size = (try? FileManager.default.attributesOfItem(atPath: trimmed.path)[.size] as? NSNumber)?.int64Value ?? 0
            print("TRIM_OK=\(trimmed.path) size=\(size)")
            let f = try? AVAudioFile(forReading: trimmed)
            if let f {
                print("TRIM_DUR=\(Double(f.length) / f.processingFormat.sampleRate)")
            }
        } catch {
            print("TRIM_ERROR=\(error.localizedDescription)")
        }

        // 3) 长静音跳剪
        do {
            let cut = try await AudioEditor.removeLongSilences(url: src, minSilence: 0.5)
            let f = try? AVAudioFile(forReading: cut.url)
            let dur = f.map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
            print("JUMPCUT_OK removed=\(String(format: "%.2f", cut.removed))s newDur=\(String(format: "%.2f", dur))s")
        } catch {
            print("JUMPCUT_INFO=\(error.localizedDescription)")
        }

        // 4) 标准化 + 降噪
        do {
            let normalized = try await AudioEditor.normalizeAndDenoise(url: src)
            let size = (try? FileManager.default.attributesOfItem(atPath: normalized.path)[.size] as? NSNumber)?.int64Value ?? 0
            print("NORM_OK=\(normalized.path) size=\(size)")
        } catch {
            print("NORM_ERROR=\(error.localizedDescription)")
        }

        done.finish()
        exit(0)
    }

    while !done.isFinished {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    return true
}

if MainActor.assumeIsolated({ renderPreviewIfRequested() }) {
    exit(0)
}

if MainActor.assumeIsolated({ runRecordingSelfTest() }) {
    exit(0)
}

if MainActor.assumeIsolated({ runEditSelfTest() }) {
    exit(0)
}

var snapshotDelegate: SnapshotDelegate?

MainActor.assumeIsolated {
    let app = NSApplication.shared

    if let i = CommandLine.arguments.firstIndex(of: "--snapshot-window") {
        let out = (i + 1 < CommandLine.arguments.count && !CommandLine.arguments[i + 1].hasPrefix("--"))
            ? CommandLine.arguments[i + 1] : "/tmp/ui_window.png"
        let variant = (i + 2 < CommandLine.arguments.count && !CommandLine.arguments[i + 2].hasPrefix("--"))
            ? CommandLine.arguments[i + 2] : "root"
        let d = SnapshotDelegate(outPath: out, variant: variant)
        snapshotDelegate = d
        app.delegate = d
        app.run()
        exit(0)
    }

    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
