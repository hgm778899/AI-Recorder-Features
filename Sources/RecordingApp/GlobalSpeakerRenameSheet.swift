import SwiftUI

/// 跨录音说话人改名：把某个说话人在**所有录音**里的名字一起改掉。
///
/// 单条录音里改名只影响那一条；这里改的是「同一个人」在全部录音中的统一称呼，
/// 配合声纹聚类使用效果最好（聚类后统一叫「张三」，这里再改成真名）。
struct GlobalSpeakerRenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: RecordingStore

    /// 选中的说话人
    @State private var selected: String?
    /// 是否显示改名弹窗
    @State private var showRenameAlert = false
    /// 新名字
    @State private var newName = ""
    /// 冲突提示（新名字已被别的说话人占用）
    @State private var conflict: String?
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(String(localized: "把同一个人在所有录音里的称呼统一改掉。"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.5))

                    // 说话人列表
                    if store.allSpeakerNames.isEmpty {
                        Text(String(localized: "还没有识别出的说话人"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.4))
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(String(localized: "全部说话人（\(store.allSpeakerNames.count)）"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.text(0.45))
                            ForEach(store.allSpeakerNames, id: \.self) { name in
                                speakerRow(name)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle(String(localized: "跨录音改名"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .alert(String(localized: "改名"), isPresented: Binding(
                get: { showRenameAlert },
                set: { if !$0 { showRenameAlert = false; selected = nil } }
            )) {
                TextField(String(localized: "新名字"), text: $newName)
                Button(String(localized: "取消"), role: .cancel) {
                    showRenameAlert = false
                    selected = nil
                }
                Button(String(localized: "全部改名")) {
                    applyRename()
                }
            } message: {
                if let conflict {
                    Text(conflict)
                } else if let s = selected {
                    Text(String(localized: "「\(s)」将改为「\(newName)」，出现在所有录音里。"))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 480)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func speakerRow(_ name: String) -> some View {
        let count = store.recordingCount(forSpeaker: name)
        let on = selected == name
        return Button {
            // 点按直接弹改名框（不自动弹，否则会挡住列表）
            selected = name
            newName = name
            conflict = nil
            showRenameAlert = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(on ? Color.white : Theme.shared.accent)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(on ? Theme.shared.accent : Theme.shared.accent.opacity(0.12)))
                Text(name)
                    .font(.system(size: 13, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Color.white : Theme.text(0.85))
                Spacer()
                Text(String(localized: "\(count) 条录音"))
                    .font(.system(size: 10))
                    .foregroundStyle(on ? Color.white.opacity(0.8) : Theme.text(0.4))
                Image(systemName: "pencil")
                    .font(.system(size: 10))
                    .foregroundStyle(on ? Color.white.opacity(0.8) : Theme.text(0.3))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(on ? Theme.shared.accent : Theme.surface(0.04),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 执行改名
    private func applyRename() {
        guard let old = selected else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != old else {
            selected = nil
            return
        }
        // 新名字已被别的说话人占用 → 提示（避免两个不同的人被合成一个）
        if store.allSpeakerNames.contains(trimmed) {
            conflict = String(localized: "「\(trimmed)」已经是别的说话人了，换个名字或先合并这两组。")
            return
        }
        let n = store.renameSpeakerGlobally(from: old, to: trimmed)
        selected = nil
        conflict = nil
        // 提示
        NotificationCenter.default.post(name: .globalSpeakerRenamed,
                                       object: (old, trimmed, n))
    }
}

extension Notification.Name {
    static let globalSpeakerRenamed = Notification.Name("speaker.globalRenamed")
}
