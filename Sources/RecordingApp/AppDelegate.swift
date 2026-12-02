import SwiftUI
import AppKit
import AVFoundation
import Combine

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    private var recorder: AudioRecorder?
    private var store: RecordingStore?
    private var statusBar: StatusBarController?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMainMenu()

        let recorder = AppServices.recorder
        let store = AppServices.store
        let systemAudio = AppServices.systemAudio
        self.recorder = recorder
        self.store = store

        // 开发预览：--seed 灌入演示录音，便于检查菜单栏/列表等界面
        if CommandLine.arguments.contains("--seed"), store.recordings.isEmpty {
            let tags = [["方言识别", "产品评审"], ["方言识别"], ["转写准确率"], ["客户沟通"]]
            var items: [RecordingStore.Recording] = []
            for i in 0..<8 {
                var rec = DemoData.recording()
                rec.title = ["产品评审会议记录", "方言词库讨论", "转写准确率复盘", "客户沟通纪要"][i % 4]
                rec.createdAt = Date().addingTimeInterval(-Double(i) * 86_400 * 1.4)
                rec.tags = tags[i % 4]
                rec.pinned = false
                items.append(rec)
            }
            // 开发预览：--manual-order 演示手动排序（顺序与时间不同）
            if CommandLine.arguments.contains("--manual-order") {
                let order = [3, 0, 7, 1, 6, 2, 5, 4]
                for (idx, pos) in order.enumerated() where pos < items.count {
                    items[pos].manualOrder = idx
                }
                UserDefaults.standard.set("manual", forKey: "list.sortOrder")
            }
            store.recordings = items
        }

        let contentView = RootView()
            .environmentObject(recorder)
            .environmentObject(store)
            .environmentObject(systemAudio)
            // 外观由 RootView 内部根据 Theme.preferredScheme 决定（跟随系统 / 浅色 / 深色）
            .tint(Theme.shared.accent)

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "AI录音"
        window.isRestorable = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.contentView = NSHostingView(rootView: contentView)
        window.backgroundColor = .windowBackgroundColor
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 900, height: 620)
        window.center()
        window.makeKeyAndOrderFront(nil)

        // 开发预览：--demo-multiwindow 额外打开两个播放窗口
        if CommandLine.arguments.contains("--demo-multiwindow") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                for rec in store.recordings.prefix(2) {
                    PlayerWindowManager.shared.open(recording: rec, store: store)
                }
            }
        }

        // 窗口不可见 / 最小化时，停掉电平重绘
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncUIActivity() }
        }
        nc.addObserver(forName: NSWindow.didMiniaturizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncUIActivity() }
        }
        nc.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncUIActivity() }
        }

        // 菜单栏 + 全局快捷键
        statusBar = StatusBarController(recorder: recorder, store: store, window: window)

        // 录音状态变化时刷新菜单栏 + 发布小组件状态
        recorder.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.statusBar?.refresh()
                MainActor.assumeIsolated { WidgetStatePublisher.publish(store: store, recorder: recorder) }
            }
            .store(in: &cancellables)

        store.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { _ in
                MainActor.assumeIsolated { WidgetStatePublisher.publish(store: store, recorder: recorder) }
            }
            .store(in: &cancellables)

        #if os(iOS)
        // 灵动岛 / 锁屏实时录音
        recorder.$isRecording
            .receive(on: RunLoop.main)
            .sink { recording in
                if recording { LiveActivityManager.shared.start(title: "录音") }
                else { LiveActivityManager.shared.end() }
            }
            .store(in: &cancellables)
        recorder.$durationSeconds
            .receive(on: RunLoop.main)
            .sink { d in
                LiveActivityManager.shared.update(duration: d, isPaused: recorder.isPaused)
            }
            .store(in: &cancellables)

        // Watch 桥接
        WatchBridge.shared.activate()
        NotificationCenter.default.addObserver(forName: .watchRecordingCommand, object: nil, queue: .main) { note in
            guard let cmd = note.object as? String else { return }
            MainActor.assumeIsolated {
                if cmd == "start" {
                    self.startRecordingFromURL()
                } else if cmd == "stop" {
                    Task {
                        let url = await recorder.stop()
                        if let url { store.save(url: url) }
                    }
                }
            }
        }
        #endif

        // 输入设备断开：自动保存 + 切换设备续录
        recorder.$inputLostEvent
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] event in
                self?.handleInputLost(event, recorder: recorder, store: store)
            }
            .store(in: &cancellables)

        NSApp.activate(ignoringOtherApps: true)

        // 崩溃 / 断电恢复
        checkPendingRecovery(store: store)

        // iCloud 同步（若已开启）
        if store.cloud.isEnabled {
            store.syncCloud()
        }

        // 每周报告：启动时重排一次，刷新内容快照（通知内容静态，无法在投递时生成）
        Task { await DigestNotifier.refreshScheduledDigest(store: store) }

        // 开发自检：自动录音 12 秒，用于测量真实负载
        if CommandLine.arguments.contains("--auto-record") {
            runAutoRecordTest(recorder: recorder, store: store)
        }
    }

    private func syncUIActivity() {
        guard let recorder else { return }
        let hidden = !window.occlusionState.contains(.visible) || window.isMiniaturized
        recorder.setUIThrottled(hidden)
    }

    private func handleInputLost(_ event: AudioRecorder.InputLostEvent,
                                 recorder: AudioRecorder,
                                 store: RecordingStore) {
        let markers = recorder.markerItems
        if let url = event.savedURL {
            store.save(url: url, markers: markers)
        }
        recorder.markers = []
        recorder.markerItems = []
        recorder.errorMessage = String(localized: "「\(event.lostDeviceName)」已断开，已自动保存并切换设备续录")
        NSSound(named: "Basso")?.play()

        guard let uid = event.fallbackUID,
              let device = AudioRecorder.discoverDevices().first(where: { $0.uniqueID == uid }) else {
            return
        }
        Task {
            try? await recorder.start(device: device, to: makeRecordingURL())
        }
    }

    private func checkPendingRecovery(store: RecordingStore) {
        guard let pending = RecoveryCenter.pending() else { return }

        let alert = NSAlert()
        alert.messageText = "发现一段未完成的录音"
        alert.informativeText = "上次录音似乎没有正常结束。要把它保存到录音列表吗？"
        alert.addButton(withTitle: "保存到列表")
        alert.addButton(withTitle: "丢弃")
        alert.alertStyle = .warning

        if alert.runModal() == .alertFirstButtonReturn {
            store.save(url: pending.url)
        } else {
            try? FileManager.default.removeItem(at: pending.url)
        }
        RecoveryCenter.discardMarker()
    }

    private func runAutoRecordTest(recorder: AudioRecorder, store: RecordingStore) {
        let devices = AudioRecorder.discoverDevices()
        guard let device = devices.first(where: {
            $0.localizedName.contains("麦克风") || $0.localizedName.lowercased().contains("microphone")
        }) ?? devices.first else { return }

        Task { @MainActor in
            do {
                if CommandLine.arguments.contains("--hide-window") {
                    self.window.miniaturize(nil)
                }
                try await recorder.start(device: device, to: makeRecordingURL())
                print("AUTO_RECORD_STARTED \(device.localizedName) isRecording=\(recorder.isRecording)")
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                print("BEFORE_STOP isRecording=\(recorder.isRecording)")
                let markers = recorder.markerItems
                let url = await recorder.stop()
                print("AUTO_RECORD_STOPPED \(url?.path ?? "nil")")
                if let url { store.save(url: url, markers: markers) }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            } catch {
                print("AUTO_RECORD_ERROR \(error.localizedDescription)")
            }
            exit(0)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 关掉主窗口后继续留在菜单栏，后台录音不中断
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            window?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    // MARK: - URL Scheme（小组件 / 快捷方式唤起）
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { handle(url: url) }
    }

    private func handle(url: URL) {
        guard url.scheme == "recordingapp" else { return }
        switch url.host {
        case "record":
            startRecordingFromURL()
        case "template":
            // 模板分享链接：导入模板
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            _ = MainActor.assumeIsolated {
                TemplateShareImporter.shared.handle(url: url)
            }
        default:
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
    }

    private func startRecordingFromURL() {
        guard let recorder, let store else { return }
        let devices = AudioRecorder.discoverDevices()
        guard let device = devices.first(where: { $0.uniqueID == recorder.selectedDeviceUID })
                ?? devices.first else { return }
        Task {
            do {
                try await recorder.start(device: device, to: makeRecordingURL())
            } catch {
                recorder.errorMessage = error.localizedDescription
            }
        }
        WidgetStatePublisher.publish(store: store, recorder: recorder)
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// 没有主菜单时 Cmd+Q / Cmd+W 都不工作
    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem(title: String(localized: "AI录音"), action: nil, keyEquivalent: "")
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: String(localized: "关于 AI录音"),
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "隐藏 AI录音"),
                        action: #selector(NSApplication.hide(_:)),
                        keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "退出 AI录音"),
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")

        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: String(localized: "窗口"))
        windowItem.submenu = windowMenu
        windowMenu.addItem(withTitle: String(localized: "最小化"),
                           action: #selector(NSWindow.performMiniaturize(_:)),
                           keyEquivalent: "m")
        windowMenu.addItem(withTitle: String(localized: "关闭窗口"),
                           action: #selector(NSWindow.performClose(_:)),
                           keyEquivalent: "w")

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
