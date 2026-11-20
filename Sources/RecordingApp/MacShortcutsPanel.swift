#if os(macOS)
import SwiftUI

/// ⌘/ 唤起的快捷键一览：按场景分组，只列 Mac 端实际可用的组合。
struct MacShortcutsPanel: View {
    @Binding var isPresented: Bool
    @ObservedObject private var theme = Theme.shared

    private struct Item: Identifiable {
        let id = UUID()
        let keys: [String]
        let title: String
    }

    private struct Section: Identifiable {
        let id = UUID()
        let title: String
        let items: [Item]
    }

    private let sections: [Section] = [
        Section(title: "全局", items: [
            Item(keys: ["⌘", "F"], title: "搜索所有录音"),
            Item(keys: ["⌘", "/"], title: "显示快捷键"),
            Item(keys: ["⌘", "Q"], title: "退出应用")
        ]),
        Section(title: "录音", items: [
            Item(keys: ["⌥", "⌘", "R"], title: "开始 / 停止录音"),
            Item(keys: ["⌘", "R"], title: "录音页内开始 / 暂停"),
            Item(keys: ["⌘", "M"], title: "打一个标记")
        ]),
        Section(title: "录音列表", items: [
            Item(keys: ["⌘", "A"], title: "全选"),
            Item(keys: ["⌘", "E"], title: "导出选中"),
            Item(keys: ["⌫"], title: "删除选中"),
            Item(keys: ["⌘", "点击"], title: "多选切换"),
            Item(keys: ["⇧", "点击"], title: "连选一段"),
            Item(keys: ["↑", "↓"], title: "切换预览"),
            Item(keys: ["↵"], title: "打开选中录音")
        ]),
        Section(title: "播放", items: [
            Item(keys: ["空格"], title: "播放 / 暂停"),
            Item(keys: ["⌘", "S"], title: "导出音频"),
            Item(keys: ["⌘", "E"], title: "分享卡片"),
            Item(keys: ["⌘", "F"], title: "查找转写"),
            Item(keys: ["⌘", "Z"], title: "退出裁剪编辑")
        ]),
        Section(title: "转写编辑", items: [
            Item(keys: ["↑", "↓"], title: "选句"),
            Item(keys: ["↵"], title: "编辑当前句"),
            Item(keys: ["⇥"], title: "编辑下一句"),
            Item(keys: ["⌘", "⌫"], title: "删除当前段"),
            Item(keys: ["esc"], title: "退出编辑")
        ])
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.cardBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(LocalizedStringKey(section.title))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.text(0.32))

                            ForEach(section.items) { item in
                                HStack(spacing: 10) {
                                    HStack(spacing: 3) {
                                        ForEach(Array(item.keys.enumerated()), id: \.offset) { _, key in
                                            keyCap(key)
                                        }
                                    }
                                    .frame(minWidth: 76, alignment: .leading)

                                    Text(LocalizedStringKey(item.title))
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.text(0.72))

                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }

            Divider().overlay(Theme.cardBorder)
            footer
        }
        .frame(width: 430, height: 560)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
        .onKeyPress(.escape) {
            isPresented = false
            return .handled
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.accent)
            Text("快捷键")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text())
            Spacer(minLength: 8)
            Button {
                isPresented = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                    .frame(width: 22, height: 22)
                    .background(Theme.surface(0.05), in: Circle())
                    .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text("按")
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.3))
            keyCap("esc")
            Text("关闭")
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.3))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(Theme.surface(0.02))
    }

    private func keyCap(_ key: String) -> some View {
        Text(key)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(Theme.text(0.6))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
    }
}
#endif
