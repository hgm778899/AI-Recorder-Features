#if os(macOS)
import AppKit
import SwiftUI

/// Mac 多窗口：为单条录音打开独立播放窗口，便于多条对照。
@MainActor
final class PlayerWindowManager {
    static let shared = PlayerWindowManager()

    private var controllers: [UUID: NSWindowController] = [:]

    private init() {}

    func open(recording: RecordingStore.Recording, store: RecordingStore) {
        // 已打开则前置，不重复创建
        if let existing = controllers[recording.id] {
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let root = PlayerView(recording: recording)
            .environmentObject(store)
            .tint(Theme.shared.accent)

        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.title = recording.title
        window.titleVisibility = .visible
        window.subtitle = recording.createdAt.formatted(.dateTime.year().month().day().hour().minute())
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 1080, height: 760))
        window.minSize = NSSize(width: 860, height: 600)
        window.isReleasedWhenClosed = false
        // 多窗口错位摆放，避免完全重叠
        let offset = CGFloat(controllers.count % 5) * 28
        window.center()
        var origin = window.frame.origin
        origin.x += offset
        origin.y -= offset
        window.setFrameOrigin(origin)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let controller = NSWindowController(window: window)
        controllers[recording.id] = controller

        // 关窗后清理引用，下次可重新打开
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.controllers[recording.id] = nil
            }
        }
    }

    func openAll(_ recordings: [RecordingStore.Recording], store: RecordingStore) {
        for rec in recordings.prefix(6) {
            open(recording: rec, store: store)
        }
    }
}
#endif
