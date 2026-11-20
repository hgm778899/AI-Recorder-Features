import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case recorder = "录音"
    case list = "录音列表"
    case stats = "统计"
    case settings = "设置"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .recorder: return "mic.fill"
        case .list: return "list.bullet.rectangle"
        case .stats: return "chart.bar.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

/// 根视图：极光底色 + 悬浮玻璃切换栏
/// iOS 上标签栏在底部（原生手感），录音时自动隐藏进入「沉浸模式」；macOS 上放顶部。
struct RootView: View {
    @EnvironmentObject private var recorder: AudioRecorder
    @EnvironmentObject private var store: RecordingStore
    @ObservedObject private var theme = Theme.shared
    @ObservedObject private var privacy = PrivacyLock.shared
    @Namespace private var tabNS
    @Namespace private var glassNS
    @State private var tab: AppTab = .recorder
    #if os(macOS)
    /// ⌘F 全局搜索浮层
    @State private var showGlobalSearch = false
    /// ⌘/ 快捷键一览
    @State private var showShortcuts = false
    #endif
    @State private var showOnboarding = false
    @AppStorage("app.didOnboard") private var didOnboard = false

    init() {
        // 开发预览：--tab list|stats|settings 直接进入对应分类
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--tab"), i + 1 < args.count {
            switch args[i + 1] {
            case "list": _tab = State(initialValue: .list)
            case "stats": _tab = State(initialValue: .stats)
            case "settings": _tab = State(initialValue: .settings)
            default: break
            }
        }
    }
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject private var shareImporter = TemplateShareImporter.shared
    @State private var shareToast: String?

    var body: some View {
        ZStack {
            AppCanvasBackground()

            #if os(iOS)
            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !recorder.isRecording {
                    Rectangle()
                        .fill(Theme.cardBorder)
                        .frame(height: 0.5)
                    tabBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: recorder.isRecording)
            #else
            MacRootSplitView(tab: $tab) {
                content
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(theme.preferredScheme)
        // 跟随系统：把当前系统外观同步给 Theme（显式浅/深色时该回调不生效）
        .syncSystemColorScheme()
        .overlay {
            // 外观切换过渡遮罩（Theme.setAppearance 驱动）
            theme.veilColor
                .opacity(theme.veilOpacity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay {
            if privacy.isLocked { lockScreen }
        }
        #if os(macOS)
        .onAppear {
            // 开发预览：--demo-search 直接打开全局搜索浮层
            if CommandLine.arguments.contains("--demo-search") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    showGlobalSearch = true
                }
            }
            // 开发预览：--demo-shortcuts 直接打开快捷键面板
            if CommandLine.arguments.contains("--demo-shortcuts") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    showShortcuts = true
                }
            }
        }
        .modifier(MacShortcutsModifier(isPresented: $showShortcuts))
        .modifier(MacGlobalSearchModifier(isPresented: $showGlobalSearch) { id, time in
            withAnimation(.easeOut(duration: 0.2)) { tab = .list }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NotificationCenter.default.post(
                    name: .macOpenPlayer,
                    object: ["id": id, "time": time]
                )
            }
        })
        #endif
        .sheet(isPresented: $showOnboarding) { OnboardingView() }
        .onAppear {
            // 开发预览模式不弹引导页，避免遮挡 UI 验证
            if !didOnboard && !DemoData.isDemo { showOnboarding = true }
        }
        .overlay(alignment: .top) {
            // 分享链接导入提示
            if let msg = shareToast {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                    Text(msg)
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Theme.text())
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Theme.surface(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(10)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .widgetStartRecording)) { _ in
            startRecordingFromExternal()
        }
        .onReceive(NotificationCenter.default.publisher(for: .widgetOpenRecorder)) { _ in
            withAnimation(.easeOut(duration: 0.2)) { tab = .recorder }
        }
        .onReceive(NotificationCenter.default.publisher(for: .widgetStopRecording)) { _ in
            stopRecordingFromExternal()
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: .watchRecordingCommand)) { note in
            guard let cmd = note.object as? String else { return }
            if cmd == "start" {
                startRecordingFromExternal()
            } else if cmd == "stop" {
                stopRecordingFromExternal()
            }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .macShowLibrary)) { _ in
            withAnimation(.easeOut(duration: 0.2)) { tab = .list }
        }
        .onReceive(NotificationCenter.default.publisher(for: .macOpenRecording)) { note in
            guard let id = note.object as? UUID else { return }
            withAnimation(.easeOut(duration: 0.2)) { tab = .list }
            // 让列表页把它设为预览/打开
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NotificationCenter.default.post(name: .macPreviewRecording, object: id)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .externalAudioImported)) { note in
            let n = note.object as? Int ?? 1
            withAnimation(.easeInOut(duration: 0.25)) { tab = .list }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                shareToast = String(localized: "已导入 \(n) 个音频")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                withAnimation(.easeOut(duration: 0.25)) { shareToast = nil }
            }
        }
        .onChange(of: shareImporter.pendingLink) { _, link in
            guard let link else { return }
            let ok = shareImporter.importNow(link)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                shareToast = shareImporter.lastMessage
            }
            if ok {
                // 导入后跳到设置页，方便继续配置
                withAnimation(.easeInOut(duration: 0.25)) { tab = .settings }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                withAnimation(.easeOut(duration: 0.25)) { shareToast = nil }
            }
        }
    }

    // MARK: - 小组件深链

    /// 小组件「开始录音」：切到录音页，选首选输入设备后立即开录
    private func startRecordingFromExternal() {
        withAnimation(.easeOut(duration: 0.2)) { tab = .recorder }
        guard !recorder.isRecording else { return }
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
    }

    /// 小组件「打开录音」在录音中时只负责回到 App；这里保留停止入口给快捷指令
    private func stopRecordingFromExternal() {
        guard recorder.isRecording else { return }
        Task {
            let url = await recorder.stop()
            if let url { store.save(url: url) }
        }
    }

    private var lockScreen: some View {
        ZStack {
            AppCanvasBackground()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Theme.text(0.55))
                Text("录音已锁定")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.text())
                Text("使用 \(privacy.biometryName) 解锁以查看你的录音")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.5))
                Button {
                    Task { await privacy.unlock() }
                } label: {
                    Label("解锁", systemImage: "lock.open.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .transition(.opacity)
        .onAppear { Task { await privacy.unlock() } }
    }

    private var content: some View {
        ZStack {
            switch tab {
            case .recorder:
                RecorderView()
                    .transition(.asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
            case .list:
                RecordingsListView()
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
            case .stats:
                #if os(macOS)
                MacStatsDashboard()
                    .transition(.opacity)
                #else
                StatsView()
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
                #endif
            case .settings:
                SettingsView()
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
            }
        }
        #if os(iOS)
        .frame(maxWidth: horizontalSizeClass == .regular ? 800 : .infinity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.25), value: horizontalSizeClass)
        #endif
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { item in
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        tab = item
                    }
                    Haptics.impact()
                } label: {
                    Group {
                        if iOS {
                            VStack(spacing: 3) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 18, weight: .medium))
                                Text(LocalizedStringKey(item.rawValue))
                                    .font(.system(size: 10, weight: .medium))
                            }
                        } else {
                            HStack(spacing: 6) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 12, weight: .medium))
                                Text(LocalizedStringKey(item.rawValue))
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                    }
                    .foregroundStyle(tab == item ? theme.accent : Theme.navIdle.opacity(0.65))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, iOS ? 7 : 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(tab == item ? [.isSelected, .isButton] : [.isButton])
            }
        }
        .padding(.horizontal, iOS ? 8 : 16)
        .background(Theme.card)
    }

    private var iOS: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }
}

extension Notification.Name {
    /// 从外部 App 导入音频完成（object 为导入数量）
    static let externalAudioImported = Notification.Name("audio.externalImported")
    /// 打开录音链路诊断（设置里长按版本号触发）
    static let showRecordSelfTest = Notification.Name("record.showSelfTest")
    /// Mac 录音检查器：跳到录音列表
    static let macShowLibrary = Notification.Name("mac.showLibrary")
    /// 菜单栏「最近录音」：跳到列表并定位某条录音
    static let macOpenRecording = Notification.Name("mac.openRecording")
    /// 列表页收到后切到该录音的预览
    static let macPreviewRecording = Notification.Name("mac.previewRecording")
    /// 全局搜索选中后打开播放页（object 为 ["id": UUID, "time": Double]）
    static let macOpenPlayer = Notification.Name("mac.openPlayer")
    /// 小组件深链：开始 / 停止录音
    static let widgetStartRecording = Notification.Name("widget.startRecording")
    static let widgetStopRecording = Notification.Name("widget.stopRecording")
    /// 小组件录音中「打开录音」：切到录音页但不改变录音状态
    static let widgetOpenRecorder = Notification.Name("widget.openRecorder")
}

#if os(macOS)
/// ⌘F 全局搜索浮层 + 快捷键
private struct MacGlobalSearchModifier: ViewModifier {
    @Binding var isPresented: Bool
    var onOpen: (UUID, Double) -> Void

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPresented {
                    ZStack {
                        Color.black.opacity(0.22)
                            .ignoresSafeArea()
                            .onTapGesture { isPresented = false }

                        MacGlobalSearchPanel(isPresented: $isPresented, onOpen: onOpen)
                            .padding(.top, 90)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                    .transition(.opacity)
                }
            }
            .background {
                Button("") { isPresented.toggle() }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0)
                    .frame(width: 0, height: 0)
            }
    }
}
#endif

#if os(macOS)
/// ⌘/ 快捷键一览浮层
private struct MacShortcutsModifier: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPresented {
                    ZStack {
                        Color.black.opacity(0.22)
                            .ignoresSafeArea()
                            .onTapGesture { isPresented = false }
                        MacShortcutsPanel(isPresented: $isPresented)
                    }
                    .transition(.opacity)
                }
            }
            .background {
                Button("") { isPresented.toggle() }
                    .keyboardShortcut("/", modifiers: .command)
                    .opacity(0)
                    .frame(width: 0, height: 0)
            }
    }
}
#endif
