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
        item.button?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "录音")
        item.button?.toolTip = "录音 · ⌥⌘R 开始/停止"
        statusItem = item
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let recordItem = NSMenuItem(
            title: recorder.isRecording ? "停止并保存" : "开始录音",
            action: #selector(toggleRecording),
            keyEquivalent: "r"
        )
        recordItem.keyEquivalentModifierMask = [.command, .option]
        recordItem.target = self
        menu.addItem(recordItem)

        if recorder.isRecording {
            let pauseItem = NSMenuItem(
                title: recorder.isPaused ? "继续录音" : "暂停",
                action: #selector(togglePause),
                keyEquivalent: ""
            )
            pauseItem.target = self
            menu.addItem(pauseItem)

            let markItem = NSMenuItem(title: "打点标记", action: #selector(addMarker), keyEquivalent: "")
            markItem.target = self
            menu.addItem(markItem)

            let state = NSMenuItem(title: "● 录音中 \(formatDuration(recorder.durationSeconds))",
                                   action: nil, keyEquivalent: "")
            state.isEnabled = false
            menu.insertItem(state, at: 0)
        }

        menu.addItem(.separator())

        let showItem = NSMenuItem(title: "打开主窗口", action: #selector(showWindow), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出录音", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    func refresh() {
        statusItem?.button?.image = NSImage(
            systemSymbolName: recorder.isRecording ? "record.circle.fill" : "mic.fill",
            accessibilityDescription: "录音"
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
