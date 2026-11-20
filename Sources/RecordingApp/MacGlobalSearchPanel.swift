#if os(macOS)
import SwiftUI

/// Mac 全局搜索浮层：⌘F 唤起，跨所有录音检索转写全文。
/// 方向键选结果、回车打开并定位到命中时间、Esc 关闭。
struct MacGlobalSearchPanel: View {
    @EnvironmentObject private var store: RecordingStore
    @ObservedObject private var theme = Theme.shared

    @Binding var isPresented: Bool
    /// 选中结果后回调（录音 id + 命中时间）
    var onOpen: (UUID, Double) -> Void

    @State private var query = ""
    @State private var mode: TranscriptSearch.Mode = .plain
    @State private var groups: [GlobalSearch.Group] = []
    @State private var busy = false
    @State private var selectedIndex = 0
    @FocusState private var fieldFocused: Bool

    /// 扁平化结果，便于方向键导航
    private var flatResults: [(group: GlobalSearch.Group, result: GlobalSearch.Result)] {
        groups.flatMap { group in group.results.map { (group, $0) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
            Divider().overlay(Theme.cardBorder)
            resultsList
            Divider().overlay(Theme.cardBorder)
            footer
        }
        .frame(width: 640, height: 460)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
        .onAppear {
            fieldFocused = true
            // 开发预览：--demo-search 预填关键词，便于检查结果排版
            if CommandLine.arguments.contains("--demo-search"), query.isEmpty {
                query = "方言"
            }
            recompute()
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
            recompute()
        }
        .onChange(of: mode) { _, _ in
            selectedIndex = 0
            recompute()
        }
        .onKeyPress(.downArrow) {
            guard !flatResults.isEmpty else { return .handled }
            selectedIndex = min(selectedIndex + 1, flatResults.count - 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            selectedIndex = max(selectedIndex - 1, 0)
            return .handled
        }
        .onKeyPress(.return) {
            openSelected()
            return .handled
        }
        .onKeyPress(.escape) {
            isPresented = false
            return .handled
        }
    }

    // MARK: - 输入

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.text(0.35))

            TextField("搜索所有录音的转写…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(Theme.text())
                .focused($fieldFocused)
                .autocorrectionDisabled()

            if busy {
                ProgressView().controlSize(.small)
            }

            modePicker
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(TranscriptSearch.Mode.allCases) { m in
                let on = mode == m
                Button {
                    mode = m
                } label: {
                    Text(m.title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(on ? theme.accent : Theme.text(0.4))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(on ? theme.accent.opacity(0.12) : .clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Theme.surface(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 1))
    }

    // MARK: - 结果

    @ViewBuilder
    private var resultsList: some View {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            placeholder("输入关键词，跨全部录音搜索转写", icon: "text.magnifyingglass")
        } else if flatResults.isEmpty {
            placeholder(busy ? "搜索中…" : "没有找到匹配的句子", icon: "magnifyingglass")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(flatResults.enumerated()), id: \.offset) { index, item in
                            resultRow(item.group, item.result, selected: index == selectedIndex)
                                .id(index)
                                .onTapGesture {
                                    selectedIndex = index
                                    openSelected()
                                }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: selectedIndex) { _, newValue in
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
        }
    }

    private func resultRow(_ group: GlobalSearch.Group,
                           _ result: GlobalSearch.Result,
                           selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(formatDuration(result.time))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.text(0.35))
                .frame(width: 44, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(group.recordingTitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.text(0.45))
                    .lineLimit(1)
                Text(result.context.isEmpty ? result.snippet : result.context)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.85))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(selected ? theme.accent.opacity(0.1) : .clear)
        .contentShape(Rectangle())
    }

    private func placeholder(_ text: String, icon: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.text(0.28))
            Text(LocalizedStringKey(text))
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.38))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 12) {
            Text("\(flatResults.count) 处命中 · \(groups.count) 条录音")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text(0.3))

            Spacer(minLength: 8)

            hint("↑↓", "选择")
            hint("↵", "打开")
            hint("esc", "关闭")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Theme.surface(0.02))
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            Text(key)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text(0.45))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 3))
            Text(LocalizedStringKey(label))
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.3))
        }
    }

    // MARK: - 行为

    private func openSelected() {
        let items = flatResults
        guard items.indices.contains(selectedIndex) else { return }
        let item = items[selectedIndex]
        isPresented = false
        onOpen(item.group.recordingID, item.result.time)
    }

    private func recompute() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            groups = []
            busy = false
            return
        }
        busy = true
        let currentMode = mode
        let recordings = store.recordings
        Task.detached(priority: .userInitiated) {
            let found = GlobalSearch.search(query: q,
                                            recordings: recordings,
                                            mode: currentMode,
                                            caseSensitive: false)
            await MainActor.run {
                groups = found
                busy = false
            }
        }
    }
}
#endif
