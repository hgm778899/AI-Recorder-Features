#if os(macOS)
import SwiftUI

/// Mac 主壳：自绘侧边栏 + 工作区。
/// 不用 NavigationSplitView —— 它的侧边栏材质由 AppKit 绘制，不跟随主题深浅色。
struct MacRootSplitView<Content: View>: View {
    @Binding var tab: AppTab
    @ViewBuilder var content: () -> Content

    @EnvironmentObject private var store: RecordingStore
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 210)
            Rectangle()
                .fill(Theme.cardBorder)
                .frame(width: 1)
            content()
                // 录音与列表用满宽（列表是三栏）；统计/设置限制阅读宽度
                .frame(maxWidth: (tab == .stats || tab == .settings) ? 960 : .infinity,
                       maxHeight: .infinity,
                       alignment: .top)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.pageBackground)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.pageBackground)
        .preferredColorScheme(theme.preferredScheme)
        .tint(theme.accent)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand

            VStack(alignment: .leading, spacing: 2) {
                groupLabel("工作台")
                ForEach([AppTab.recorder, .list, .stats]) { item in
                    sidebarRow(item)
                }
                groupLabel("系统")
                sidebarRow(.settings)
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 0)
            footer
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.card)
    }

    private var brand: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text("AI录音")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text())
            }
            Text("本地优先 · 仅存本机")
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.38))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 22)
        .padding(.bottom, 14)
    }

    private func groupLabel(_ title: String) -> some View {
        Text(LocalizedStringKey(title))
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Theme.text(0.32))
            .padding(.horizontal, 8)
            .padding(.top, 14)
            .padding(.bottom, 5)
    }

    private func sidebarRow(_ item: AppTab) -> some View {
        let selected = tab == item
        return Button {
            withAnimation(.easeOut(duration: 0.16)) { tab = item }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon(for: item))
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                Text(LocalizedStringKey(item.rawValue))
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                Spacer(minLength: 0)
                if item == .list, !store.recordings.isEmpty {
                    Text("\(store.recordings.count)")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.text(0.32))
                }
            }
            .foregroundStyle(selected ? theme.accent : Theme.text(0.7))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? theme.accent.opacity(0.12) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
    }

    private func icon(for item: AppTab) -> String {
        switch item {
        case .recorder: return "waveform"
        case .list: return "list.bullet.rectangle"
        case .stats: return "chart.bar.xaxis"
        case .settings: return "gearshape"
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("⌥⌘R")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                Text("开始/停止")
                    .font(.system(size: 9))
            }
            .foregroundStyle(Theme.text(0.38))

            Text("\(store.recordings.count) 条录音 · 本地优先")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text(0.28))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.cardBorder)
                .frame(height: 1)
        }
    }
}
#endif
