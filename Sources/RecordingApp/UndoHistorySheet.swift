import SwiftUI

/// 撤销历史面板：列出所有可撤销的批量操作，可逐条回滚。
struct UndoHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: RecordingStore
    @ObservedObject private var stack = UndoStack.shared
    /// 回滚结果提示
    @State private var note: String?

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
                            ForEach(stack.entries.reversed()) { entry in
                                HStack(spacing: 9) {
                                    Image(systemName: icon(for: entry.title))
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.shared.accent)
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(Theme.text(0.85))
                                        Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.text(0.4))
                                    }
                                    Spacer()
                                    Button {
                                        if let e = stack.popSnapshot(), !e.markers.isEmpty {
                                            store.restoreMarkers(e.markers)
                                            note = String(localized: "已回滚「\(e.title)」")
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
                                .padding(.vertical, 2)
                            }
                        } header: {
                            Text(String(localized: "可回滚的操作"))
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

    /// 按标题猜图标
    private func icon(for title: String) -> String {
        if title.contains("归组") { return "folder.badge.plus" }
        if title.contains("改色") { return "paintpalette" }
        if title.contains("删除") { return "trash" }
        return "arrow.uturn.backward"
    }
}
