import SwiftUI

/// 跨录音片段库：汇总所有录音里收藏的 A-B 片段，勾选后合成一条高光录音。
struct GlobalClipLibrarySheet: View {
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = Theme.shared

    /// 合成成功后回调（父页面用来提示与定位新录音）
    var onCreated: (RecordingStore.Recording) -> Void = { _ in }

    @State private var selected: Set<UUID> = []
    /// 自定义合成顺序；nil 表示按录音时间从早到晚
    @State private var customOrder: [UUID]?
    /// 正在拖动的条目与悬停目标
    @State private var draggingID: UUID?
    @State private var dropTargetID: UUID?
    @State private var showNamePrompt = false
    @State private var titleDraft = ""
    @State private var compiling = false
    @State private var errorText: String?

    private struct Entry: Identifiable {
        let recording: RecordingStore.Recording
        let clip: RecordingClip
        var id: UUID { clip.id }
    }

    private struct Group: Identifiable {
        let recording: RecordingStore.Recording
        let entries: [Entry]
        var id: UUID { recording.id }
    }

    // MARK: - 数据

    /// 默认浏览分组：录音从新到旧
    private var groups: [Group] {
        store.recordings
            .filter { !$0.clips.isEmpty }
            .sorted { $0.createdAt > $1.createdAt }
            .map { rec in
                Group(recording: rec,
                      entries: rec.clips
                        .sorted { $0.start < $1.start }
                        .map { Entry(recording: rec, clip: $0) })
            }
    }

    private var allEntries: [Entry] { groups.flatMap(\.entries) }
    private var allByID: [UUID: Entry] { Dictionary(uniqueKeysWithValues: allEntries.map { ($0.id, $0) }) }

    /// 默认合成顺序：录音从早到晚，同一录音内按片段起点
    private var chronologicalEntries: [Entry] {
        allEntries.sorted { a, b in
            if a.recording.id == b.recording.id {
                if a.clip.start != b.clip.start { return a.clip.start < b.clip.start }
                return a.clip.id.uuidString < b.clip.id.uuidString
            }
            if a.recording.createdAt != b.recording.createdAt {
                return a.recording.createdAt < b.recording.createdAt
            }
            if a.recording.title != b.recording.title {
                return a.recording.title < b.recording.title
            }
            return a.clip.start < b.clip.start
        }
    }

    /// 当前列表顺序：自定义模式为自定义顺序，否则为默认时间顺序
    private var flatEntries: [Entry] {
        guard let customOrder else { return chronologicalEntries }
        let byID = allByID
        let known = customOrder.compactMap { byID[$0] }
        let rest = chronologicalEntries.filter { !customOrder.contains($0.id) }
        return known + rest
    }

    /// 合成用的已选片段，顺序与当前列表一致
    private var selectedEntries: [Entry] {
        flatEntries.filter { selected.contains($0.id) }
    }

    private var selectedDuration: Double { selectedEntries.reduce(0) { $0 + $1.clip.duration } }
    private var selectedRecordingCount: Int { Set(selectedEntries.map(\.recording.id)).count }
    private var isCustomOrder: Bool { customOrder != nil }

    // MARK: - 页面

    var body: some View {
        ZStack {
            AppCanvasBackground()

            VStack(spacing: 0) {
                header

                Divider().overlay(Theme.cardBorder)

                if allEntries.isEmpty {
                    emptyState
                } else if isCustomOrder {
                    orderedList
                } else {
                    groupedList
                }

                if !allEntries.isEmpty {
                    Divider().overlay(Theme.cardBorder)
                    footer
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 560)
        #endif
        .alert("合成高光录音", isPresented: $showNamePrompt) {
            TextField("录音标题", text: $titleDraft)
            Button("保存") { startCompile() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(isCustomOrder
                 ? String(format: String(localized: "按自定义顺序合成 %lld 个片段（%lld 条录音），约 %@"),
                          selectedEntries.count, selectedRecordingCount, formatDuration(selectedDuration))
                 : String(format: String(localized: "把 %lld 个收藏片段（%lld 条录音）合成一条新录音，约 %@"),
                          selectedEntries.count, selectedRecordingCount, formatDuration(selectedDuration)))
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("高光片段库")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.text())
                Text(String(format: String(localized: "%lld 条录音 · %lld 个片段 · 共 %@"),
                            groups.count,
                            allEntries.count,
                            formatDuration(allEntries.reduce(0) { $0 + $1.clip.duration })))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.42))
            }

            Spacer(minLength: 8)

            if allEntries.count >= 2 {
                Button {
                    if isCustomOrder {
                        customOrder = nil
                    } else {
                        customOrder = chronologicalEntries.map(\.id)
                    }
                } label: {
                    Text(isCustomOrder ? String(localized: "恢复时间顺序") : String(localized: "调整顺序"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isCustomOrder ? Theme.text(0.55) : theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            isCustomOrder ? Theme.surface(0.06) : theme.accent.opacity(0.1),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .help("合成前自定义片段顺序")
            }

            if !allEntries.isEmpty {
                Button {
                    toggleAll()
                } label: {
                    Text(selected.count == allEntries.count ? "取消全选" : "全选")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(theme.accent.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text(0.3))
            }
            .buttonStyle(.plain)
            .help("关闭")
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    // MARK: - 默认分组列表

    private var groupedList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text("默认按录音时间从早到晚合成")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.32))
                    .padding(.leading, 2)

                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(group.recording.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.text(0.6))
                                .lineLimit(1)
                            Text(group.recording.createdAt.formatted(.dateTime.month().day()))
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.text(0.3))
                            Spacer(minLength: 4)
                            Text("\(group.entries.count)")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.text(0.3))
                        }
                        .padding(.leading, 2)

                        ForEach(group.entries) { entry in
                            row(entry, position: nil, showRecording: false)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 10)
        }
    }

    // MARK: - 自定义顺序列表

    private var orderedList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 9, weight: .semibold))
                    Text("拖动行或用箭头调整顺序，合成将按此顺序")
                        .font(.system(size: 10))
                    Spacer(minLength: 6)
                }
                .foregroundStyle(Theme.text(0.4))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
                .padding(.bottom, 4)

                ForEach(Array(flatEntries.enumerated()), id: \.element.id) { index, entry in
                    row(entry, position: index + 1, showRecording: true)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .onDrop(of: [.text], isTargeted: nil) { _ in
                draggingID = nil
                dropTargetID = nil
                return false
            }
        }
    }

    /// 拖拽代理：同一面板内重排
    private struct ClipReorderDelegate: DropDelegate {
        let targetID: UUID
        let draggingID: UUID?
        let onTarget: (UUID?) -> Void
        let onDrop: (UUID) -> Bool

        func validateDrop(info: DropInfo) -> Bool {
            guard let draggingID, draggingID != targetID else { return false }
            return info.hasItemsConforming(to: [.text])
        }

        func dropEntered(info: DropInfo) {
            guard validateDrop(info: info) else { return }
            onTarget(targetID)
        }

        func dropExited(info: DropInfo) {
            onTarget(nil)
        }

        func performDrop(info: DropInfo) -> Bool {
            guard validateDrop(info: info), let draggingID else { return false }
            return onDrop(draggingID)
        }
    }

    // MARK: - 行

    private func row(_ entry: Entry, position: Int?, showRecording: Bool) -> some View {
        let on = selected.contains(entry.id)
        let isDragging = draggingID == entry.id
        let isTarget = dropTargetID == entry.id && draggingID != nil && draggingID != entry.id

        return HStack(spacing: 6) {
            // 勾选区域与右侧顺序按钮分开，避免按钮嵌套
            selectionArea(entry, on: on, position: position, showRecording: showRecording)

            if isCustomOrder {
                Button {
                    shift(entry.id, by: -1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.text(0.5))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("上移")
                .accessibilityLabel("上移")

                Button {
                    shift(entry.id, by: 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.text(0.5))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("下移")
                .accessibilityLabel("下移")

                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.text(isDragging ? 0.7 : 0.25))
                    .frame(width: 16)
                    .contentShape(Rectangle())
                    .onDrag { beginRowDrag(entry) }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(Theme.surface(on ? 0.075 : 0.04),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isTarget ? theme.accent : (on ? theme.accent.opacity(0.35) : Theme.hairline),
                    lineWidth: isTarget ? 1.5 : 1
                )
        )
        .opacity(isDragging ? 0.4 : 1)
        .onDrop(of: [.text], delegate: ClipReorderDelegate(
            targetID: entry.id,
            draggingID: draggingID,
            onTarget: { target in
                if dropTargetID != target { dropTargetID = target }
            },
            onDrop: { id in
                move(id, toward: entry.id)
                draggingID = nil
                dropTargetID = nil
                return true
            }
        ))
    }

    /// 左侧勾选 + 名称区域；自定义顺序时整块可拖拽
    @ViewBuilder
    private func selectionArea(_ entry: Entry, on: Bool, position: Int?, showRecording: Bool) -> some View {
        let content = Button {
            toggleSelection(entry)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(on ? theme.accent : Theme.text(0.25))

                if let position {
                    Text("\(position)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .frame(width: 15, height: 15)
                        .background(theme.accent.opacity(0.85), in: Circle())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.clip.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.82))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if showRecording {
                            Text(entry.recording.title)
                                .lineLimit(1)
                            Text("·")
                        }
                        Text("\(formatDuration(entry.clip.start)) – \(formatDuration(entry.clip.end)) · \(formatDuration(entry.clip.duration))")
                    }
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.38))
                }

                Spacer(minLength: 6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if isCustomOrder {
            content.onDrag { beginRowDrag(entry) }
        } else {
            content
        }
    }

    private func beginRowDrag(_ entry: Entry) -> NSItemProvider {
        withAnimation(.easeOut(duration: 0.12)) { draggingID = entry.id }
        dropTargetID = nil
        return NSItemProvider(object: entry.id.uuidString as NSString)
    }

    private func toggleSelection(_ entry: Entry) {
        if selected.contains(entry.id) {
            selected.remove(entry.id)
        } else {
            selected.insert(entry.id)
            if var order = customOrder, !order.contains(entry.id) {
                order.append(entry.id)
                customOrder = order
            }
        }
    }

    /// 拖拽：把 id 移到 target 的位置
    private func move(_ id: UUID, toward target: UUID) {
        var current = customOrder ?? flatEntries.map(\.id)
        guard let from = current.firstIndex(of: id),
              let to = current.firstIndex(of: target),
              from != to else { return }
        let item = current.remove(at: from)
        current.insert(item, at: to)
        customOrder = current
    }

    /// 箭头微调：在自定义顺序中上移 / 下移一行
    private func shift(_ id: UUID, by delta: Int) {
        var current = customOrder ?? flatEntries.map(\.id)
        guard let from = current.firstIndex(of: id) else { return }
        let to = from + delta
        guard current.indices.contains(to) else { return }
        current.swapAt(from, to)
        withAnimation(.easeOut(duration: 0.15)) {
            customOrder = current
        }
    }

    // MARK: - 空状态

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.text(0.22))
            Text("还没有收藏片段")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.text(0.55))
            Text("在播放器里设好 A-B 后点「收藏片段」，就能在这里跨录音合成高光。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.35))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 10) {
            if let errorText {
                Text(errorText)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else {
                Text(String(format: String(localized: "已选 %lld 个 · %@"),
                            selectedEntries.count, formatDuration(selectedDuration)))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.45))
            }

            Spacer(minLength: 6)

            Button { beginCompilePrompt() } label: {
                HStack(spacing: 5) {
                    if compiling {
                        ProgressView().controlSize(.mini).tint(.white)
                    } else {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    Text(compiling ? String(localized: "合成中…") : String(localized: "合成高光"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(selected.isEmpty ? Theme.text(0.35) : .white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(selected.isEmpty || compiling ? Theme.surface(0.12) : theme.accent,
                            in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty || compiling)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
        .background(Theme.surface(0.025))
    }

    // MARK: - 操作

    private func toggleAll() {
        if selected.count == allEntries.count {
            selected.removeAll()
        } else {
            selected = Set(allEntries.map(\.id))
        }
    }

    private var defaultCompilationTitle: String {
        if selectedRecordingCount == 1, let rec = selectedEntries.first?.recording {
            return String(format: String(localized: "%@ · 高光"), rec.title)
        }
        return String(format: String(localized: "高光合集 · %@"),
                      Date().formatted(.dateTime.month().day()))
    }

    private func beginCompilePrompt() {
        guard !selected.isEmpty, !compiling else { return }
        titleDraft = defaultCompilationTitle
        showNamePrompt = true
    }

    private func startCompile() {
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? defaultCompilationTitle : trimmed
        let sources = selectedEntries.map { ClipSource(recording: $0.recording, clip: $0.clip) }
        let preserveOrder = isCustomOrder
        guard !sources.isEmpty else { return }

        compiling = true
        errorText = nil

        Task {
            do {
                let output = try await ClipCompiler.compile(
                    sources,
                    fileBase: "高光合集-\(Self.fileStampFormatter.string(from: Date()))",
                    preserveGivenOrder: preserveOrder
                )
                guard let saved = store.saveCompilation(
                    url: output.url,
                    title: title,
                    duration: output.duration,
                    transcript: output.transcript,
                    segments: output.segments,
                    markers: output.markers
                ) else {
                    try? FileManager.default.removeItem(at: output.url)
                    compiling = false
                    errorText = String(localized: "高光合成失败")
                    return
                }
                compiling = false
                dismiss()
                onCreated(saved)
            } catch {
                compiling = false
                errorText = error.localizedDescription
            }
        }
    }

    private static let fileStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        return f
    }()
}
