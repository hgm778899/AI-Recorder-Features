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
    @ObservedObject private var theme = Theme.shared
    @ObservedObject private var privacy = PrivacyLock.shared
    @Namespace private var tabNS
    @Namespace private var glassNS
    @State private var tab: AppTab = .recorder
    @State private var showOnboarding = false
    @AppStorage("app.didOnboard") private var didOnboard = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject private var shareImporter = TemplateShareImporter.shared
    @State private var shareToast: String?

    var body: some View {
        ZStack {
            AuroraBackground()

            #if os(iOS)
            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !recorder.isRecording {
                    tabBar
                        .padding(.horizontal, 28)
                        .padding(.top, 8)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: recorder.isRecording)
            #else
            VStack(spacing: 0) {
                tabBar
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(theme.isLight ? .light : .dark)
        .overlay {
            if privacy.isLocked { lockScreen }
        }
        .sheet(isPresented: $showOnboarding) { OnboardingView() }
        .onAppear {
            if !didOnboard { showOnboarding = true }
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
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.surface(0.15), lineWidth: 1))
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(10)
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

    private var lockScreen: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(theme.gradient)
                Text("录音已锁定")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.text())
                Text("使用 \(privacy.biometryName) 解锁以查看你的录音")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.5))
                Button {
                    Task { await privacy.unlock() }
                } label: {
                    Label("解锁", systemImage: "lock.open.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text())
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background(theme.gradient, in: Capsule())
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
                StatsView()
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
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
        HStack(spacing: 8) {
            ForEach(AppTab.allCases) { item in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        tab = item
                    }
                    Haptics.impact()
                } label: {
                    Group {
                        if iOS {
                            VStack(spacing: 3) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 20, weight: .semibold))
                                    .symbolEffect(.bounce, value: tab)
                                Text(LocalizedStringKey(item.rawValue))
                                    .font(.system(size: 10, weight: .semibold))
                            }
                        } else {
                            HStack(spacing: 7) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .symbolEffect(.bounce, value: tab)
                                Text(LocalizedStringKey(item.rawValue))
                                    .font(.system(size: 13, weight: .semibold))
                            }
                        }
                    }
                    .foregroundStyle(tab == item ? theme.accent : Theme.navIdle)
                    .padding(.horizontal, iOS ? 18 : 16)
                    .padding(.vertical, iOS ? 8 : 9)
                    .background {
                        if tab == item {
                            // 选中：独立药丸（浅色=白，深色=淡主题色），不与栏体融合
                            Capsule()
                                .fill(Theme.isLightAppearance ? Color.white.opacity(0.98) : theme.accent.opacity(0.28))
                                .overlay(
                                    Capsule().strokeBorder(Color.black.opacity(Theme.isLightAppearance ? 0.05 : 0), lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(Theme.isLightAppearance ? 0.10 : 0), radius: 7, y: 3)
                                .matchedGeometryEffect(id: "tabIndicator", in: tabNS)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(tab == item ? [.isSelected, .isButton] : [.isButton])
            }
        }
        .padding(5)
        .background {
            Capsule()
                .fill(Color.white.opacity(Theme.isLightAppearance ? 0.86 : 0.10))
                .overlay(
                    Capsule().strokeBorder(Color.white.opacity(Theme.isLightAppearance ? 0.95 : 0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(Theme.isLightAppearance ? 0.10 : 0.30), radius: 14, y: 6)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var iOS: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }
}
