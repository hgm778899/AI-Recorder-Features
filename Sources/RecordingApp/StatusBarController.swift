#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 菜单栏常驻 + 全局快捷键（⌥⌘R 开始/结束录音）
@MainActor
final class StatusBarController: NSObject {
    private let recorder: AudioRecorder
    private let store: RecordingStore
    private weak var window: NSWindow?

    private var statusItem: NSStatusItem?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    init(recorder: AudioRecorder, store: RecordingStore, window: NSWindow?) {
        self.recorder = recorder
        self.store = store
        self.window = window
        super.init()
        setupStatusItem()
        registerHotKey()
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    // MARK: - 菜单栏
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: String(localized: "录音"))
        item.button?.toolTip = String(localized: "录音 · ⌥⌘R 开始/停止")
        statusItem = item
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let recordItem = NSMenuItem(
            title: recorder.isRecording
                ? String(localized: "停止并保存")
                : String(localized: "开始录音"),
            action: #selector(toggleRecording),
            keyEquivalent: "r"
        )
        recordItem.keyEquivalentModifierMask = [.command, .option]
        recordItem.target = self
        menu.addItem(recordItem)

        if recorder.isRecording {
            let pauseItem = NSMenuItem(
                title: recorder.isPaused
                    ? String(localized: "继续录音")
                    : String(localized: "暂停"),
                action: #selector(togglePause),
                keyEquivalent: ""
            )
            pauseItem.target = self
            menu.addItem(pauseItem)

            let markItem = NSMenuItem(title: String(localized: "打点标记"),
                                      action: #selector(addMarker), keyEquivalent: "")
            markItem.target = self
            menu.addItem(markItem)

            let stateTitle = String(format: String(localized: "录音中 %@"),
                                    formatDuration(recorder.durationSeconds))
            let state = NSMenuItem(title: "● " + stateTitle, action: nil, keyEquivalent: "")
            state.isEnabled = false
            menu.insertItem(state, at: 0)
        }

        menu.addItem(.separator())

        // 最近录音：直接跳到列表并定位
        let recent = store.recordings.prefix(5)
        if recent.isEmpty {
            let empty = NSMenuItem(title: String(localized: "还没有录音"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            let recentItem = NSMenuItem(title: String(localized: "最近录音"),
                                        action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for rec in recent {
                let title = "\(rec.title)  ·  \(formatDuration(rec.duration))"
                let item = NSMenuItem(title: title,
                                      action: #selector(openRecent(_:)),
                                      keyEquivalent: "")
                item.target = self
                item.representedObject = rec.id
                item.toolTip = rec.createdAt.formatted(.dateTime.year().month().day().hour().minute())
                submenu.addItem(item)
            }
            recentItem.submenu = submenu
            menu.addItem(recentItem)
        }

        let showItem = NSMenuItem(title: String(localized: "打开主窗口"),
                                  action: #selector(showWindow), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: String(localized: "退出录音"),
                                  action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    func refresh() {
        statusItem?.button?.image = NSImage(
            systemSymbolName: recorder.isRecording ? "record.circle.fill" : "mic.fill",
            accessibilityDescription: String(localized: "录音")
        )
        rebuildMenu()
    }

    // MARK: - 动作
    @objc private func toggleRecording() {
        if recorder.isRecording {
            stopAndSave()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        let devices = AudioRecorder.discoverDevices()
        guard let device = devices.first(where: { $0.uniqueID == recorder.selectedDeviceUID })
                ?? devices.first else { return }

        Task {
            do {
                try await recorder.start(device: device, to: makeRecordingURL())
                refresh()
            } catch {
                recorder.errorMessage = error.localizedDescription
            }
        }
    }

    private func stopAndSave() {
        Task {
            let markers = recorder.markerItems
            let url = await recorder.stop()
            if let url {
                store.save(url: url, markers: markers)
                NSSound(named: "Glass")?.play()
            }
            refresh()
        }
    }

    @objc private func togglePause() {
        if recorder.isPaused { recorder.resume() } else { recorder.pause() }
        refresh()
    }

    @objc private func addMarker() {
        recorder.addMarkerNow()
        refresh()
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .macOpenRecording, object: id)
    }

    @objc private func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - 全局快捷键
    private func registerHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(),
                            { _, _, userData in
                                guard let userData else { return noErr }
                                let controller = Unmanaged<StatusBarController>
                                    .fromOpaque(userData).takeUnretainedValue()
                                MainActor.assumeIsolated {
                                    controller.toggleRecording()
                                }
                                return noErr
                            },
                            1, &eventType, selfPtr, &eventHandler)

        let hotKeyID = EventHotKeyID(signature: OSType(0x52454352), id: 1)  // 'RECR'
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_R),
                                         UInt32(cmdKey | optionKey),
                                         hotKeyID,
                                         GetApplicationEventTarget(),
                                         0,
                                         &hotKeyRef)
        // 0 = 成功；写到 stderr 避免缓冲丢失
        FileHandle.standardError.write(Data("HOTKEY_STATUS=\(status)\n".utf8))
    }
}

#endif
