import SwiftUI

/// 撤销历史面板：列出所有可撤销的批量操作，可逐条回滚。
struct UndoHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: RecordingStore
    @ObservedObject private var stack = UndoStack.shared
    /// 回滚结果提示
    @State private var note: String?

    /// 撤销载荷（用具名结构体，避免 SwiftUI 对 4 元组类型推断超时）
    private struct Payload {
        var title: String
        var markers: [RecordingMarker]
        var recordingID: UUID?
        var renames: [RecordingStore.SpeakerRenameSnapshot]
    }
    /// 勾选要批量回滚的条目
    @State private var selectedIDs: Set<UUID> = []
    /// 是否处于批量选择模式
    @State private var batchMode = false

    /// 被勾选的条目（按时间正序 —— 回滚要从旧到新依次执行）
    private var selectedEntries: [UndoStack.Entry] {
        stack.entries.filter { selectedIDs.contains($0.id) }
    }

    /// 按分组聚合的条目（组名 → 条目）
    private var groupedEntries: [(group: String, entries: [UndoStack.Entry])] {
        var order: [String] = []
        var buckets: [String: [UndoStack.Entry]] = [:]
        for e in stack.entries {
            let key = e.group.isEmpty ? String(localized: "未分组") : e.group
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(e)
        }
        return order.map { (group: $0, entries: buckets[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if stack.entries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tray")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.text(0.25))
                        Text(String(localized: "没有可撤销的操作"))
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text(0.4))
                        Text(String(localized: "批量改组、改色、删除标记后可以在这里回滚。历史会保留，重启 App 依然在。"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.35))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if let note {
                            Section {
                                Label(note, systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.shared.accent)
                            }
                        }
                        Section {
                            ForEach(groupedEntries, id: \.group) { group in
                                // 分组头：可整组回滚
                                HStack(spacing: 6) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.text(0.45))
                                    Text(group.group)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Theme.text(0.7))
                                    Text("\(group.entries.count)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.text(0.4))
                                    Spacer()
                                    if batchMode {
                                        // 勾选整组
                                        Button {
                                            toggleGroup(group.entries)
                                        } label: {
                                            let allOn = group.entries.allSatisfy { selectedIDs.contains($0.id) }
                                            Text(allOn ? String(localized: "取消本组") : String(localized: "选中本组"))
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(Theme.shared.accent)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Button {
                                            rollbackGroup(group.entries)
                                        } label: {
                                            Text(String(localized: "整组回滚"))
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(Theme.shared.accent)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Theme.shared.accent.opacity(0.12), in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.top, 4)

                                ForEach(group.entries.reversed()) { entry in
                                    HStack(spacing: 9) {
                                        // 批量模式：勾选框
                                        if batchMode {
                                            Button {
                                                if selectedIDs.contains(entry.id) {
                                                    selectedIDs.remove(entry.id)
                                                } else {
                                                    selectedIDs.insert(entry.id)
                                                }
                                            } label: {
                                                Image(systemName: selectedIDs.contains(entry.id)
                                                      ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 15))
                                                    .foregroundStyle(selectedIDs.contains(entry.id)
                                                                     ? Theme.shared.accent : Theme.text(0.3))
                                            }
                                            .buttonStyle(.plain)
                                        } else {
                                            Image(systemName: icon(for: entry.title))
                                                .font(.system(size: 13))
                                                .foregroundStyle(Theme.shared.accent)
                                                .frame(width: 22)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(entry.title)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(Theme.text(0.85))
                                            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                                .font(.system(size: 10))
                                                .foregroundStyle(Theme.text(0.4))
                                        }
                                        Spacer()
                                        if !batchMode {
                                            Button {
                                                if let raw = stack.popSnapshot() {
                                                    applyRollback(Payload(title: raw.title,
                                                                          markers: raw.markers,
                                                                          recordingID: raw.recordingID,
                                                                          renames: raw.renames))
                                                }
                                            } label: {
                                                Text(String(localized: "回滚"))
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                                    .background(Theme.shared.accent, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                    .padding(.leading, 18)
                                }
                            }
                        } header: {
                            HStack {
                                Text(String(localized: "可回滚的操作"))
                                Spacer()
                                Button {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        batchMode.toggle()
                                        if !batchMode { selectedIDs.removeAll() }
                                    }
                                } label: {
                                    Text(batchMode ? String(localized: "完成") : String(localized: "批量回滚"))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Theme.shared.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if batchMode {
                            Section {
                                Button {
                                    rollbackSelected()
                                } label: {
                                    Label(String(localized: "回滚选中的 \(selectedIDs.count) 项"),
                                          systemImage: "arrow.uturn.backward.circle.fill")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(selectedIDs.isEmpty ? Theme.surface(0.1) : Theme.shared.accent,
                                                    in: RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                                .disabled(selectedIDs.isEmpty)

                                if !selectedIDs.isEmpty {
                                    Text(String(localized: "将按时间从早到晚依次回滚这些操作。"))
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.text(0.45))
                                }
                            }
                        }

                        Section {
                            Button(role: .destructive) {
                                stack.clear()
                            } label: {
                                Label(String(localized: "清空历史"), systemImage: "trash")
                                    .font(.system(size: 12))
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "撤销历史"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 400)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    /// 勾选/取消整组
    private func toggleGroup(_ entries: [UndoStack.Entry]) {
        let ids = Set(entries.map(\.id))
        let allOn = entries.allSatisfy { selectedIDs.contains($0.id) }
        if allOn {
            selectedIDs.subtract(ids)
        } else {
            selectedIDs.formUnion(ids)
        }
    }

    /// 整组回滚（按时间从早到晚）
    private func rollbackGroup(_ entries: [UndoStack.Entry]) {
        let ids = Set(entries.map(\.id))
        let picked = stack.popSnapshots(ids: ids)
        var applied = 0
        for item in picked {
            if !item.markers.isEmpty {
                store.restoreMarkers(item.markers, recordingID: item.recordingID)
                applied += 1
            }
            for r in item.renames { store.restoreSpeakerRenames(r); applied += 1 }
        }
        note = String(localized: "已回滚 \(applied) 项操作")
    }

    /// 批量回滚选中的操作
    private func rollbackSelected() {
        let ids = selectedIDs
        guard !ids.isEmpty else { return }
        // 按时间从早到晚依次回滚（后发生的操作先撤销才对得上状态）
        let picked = stack.popSnapshots(ids: ids)
        var applied = 0
        for item in picked {
            if !item.markers.isEmpty {
                store.restoreMarkers(item.markers, recordingID: item.recordingID)
                applied += 1
            }
            for r in item.renames { store.restoreSpeakerRenames(r); applied += 1 }
        }
        selectedIDs.removeAll()
        batchMode = false
        note = String(localized: "已回滚 \(applied) 项操作")
    }

    /// 执行一次回滚（标记或说话人改名）
    private func applyRollback(_ e: Payload) {
        if !e.markers.isEmpty {
            store.restoreMarkers(e.markers, recordingID: e.recordingID)
        }
        for r in e.renames { store.restoreSpeakerRenames(r) }
        note = String(localized: "已回滚「\(e.title)」")
    }

    /// 按标题猜图标
    private func icon(for title: String) -> String {
        if title.contains("归组") { return "folder.badge.plus" }
        if title.contains("改色") { return "paintpalette" }
        if title.contains("删除") { return "trash" }
        return "arrow.uturn.backward"
    }
}
