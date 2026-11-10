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
                    .foregroundStyle(tab == item ? .white : Theme.surface(0.55))
                    .padding(.horizontal, iOS ? 18 : 16)
                    .padding(.vertical, iOS ? 8 : 9)
                    .background {
                        if tab == item {
                            if #available(macOS 26.0, iOS 26.0, *) {
                                Capsule()
                                    .glassEffect(.regular.interactive().tint(theme.accent.opacity(0.85)), in: .capsule)
                                    .glassEffectID("tabIndicator", in: glassNS)
                                    .glassEffectUnion(id: "tabBar", namespace: glassNS)
                                    .matchedGeometryEffect(id: "tabIndicator", in: tabNS)
                                    .glassEffectTransition(.materialize)
                            } else {
                                Capsule()
                                    .fill(theme.accent)
                                    .matchedGeometryEffect(id: "tabIndicator", in: tabNS)
                            }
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
            if #available(macOS 26.0, iOS 26.0, *) {
                Capsule()
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectUnion(id: "tabBar", namespace: glassNS)
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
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
