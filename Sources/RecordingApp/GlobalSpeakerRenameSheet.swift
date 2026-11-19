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
    /// 待确认的合并（合并前先展示影响范围）
    @State private var pendingMerge: SpeakerNameMatcher.MergeGroup?
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { autoMergeScroll in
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

                    // 模糊匹配建议
                    if let s = selected, !s.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            // 改名入口
                            HStack(spacing: 8) {
                                Text(s)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.text(0.9))
                                Spacer()
                                Button {
                                    newName = s
                                    showRenameAlert = true
                                } label: {
                                    Label(String(localized: "改名"), systemImage: "pencil")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Theme.shared.accent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Theme.shared.accent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Theme.shared.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                            let sugg = SpeakerNameMatcher.suggestions(for: s,
                                                                      candidates: store.allSpeakerNames)
                            if !sugg.isEmpty {
                                Text(String(localized: "名字相近（可能是同一个人）"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.text(0.45))
                                ForEach(sugg.prefix(4)) { sug in
                                    Button {
                                        newName = sug.name
                                        showRenameAlert = true
                                    } label: {
                                        HStack(spacing: 7) {
                                            Image(systemName: "arrow.triangle.2.circlepath")
                                                .font(.system(size: 10))
                                                .foregroundStyle(Theme.shared.accent)
                                            Text(sug.name)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(Theme.text(0.85))
                                            Text(sug.reason)
                                                .font(.system(size: 10))
                                                .foregroundStyle(Theme.text(0.45))
                                            Spacer()
                                            Text(String(format: "%.0f%%", sug.score * 100))
                                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(Theme.shared.accent.opacity(0.75))
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 9))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                Text(String(localized: "点一下即可把「\(s)」统一改成建议的名字（所有录音一起改）。"))
                                    .font(.system(size: 10))
                                    .foregroundStyle(Theme.text(0.4))
                            }
                        }
                        .padding(10)
                        .background(Theme.shared.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                    }

                    // 自动合并计划（跨录音）
                    let plan = SpeakerNameMatcher.autoMergePlan(names: store.allSpeakerNames)
                    if !plan.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            EmptyView().id("autoMerge")
                            Text(String(localized: "自动合并（名字相近的可能是同一个人）"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.text(0.45))
                            ForEach(plan) { g in
                                autoMergeRow(g)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 9))
                            }
                            Text(String(localized: "合并会把所有录音里这些名字都改成规范名，可撤销。"))
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.text(0.4))
                        }
                        .padding(10)
                        .background(Theme.shared.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                    }
                }
                .padding(20)
            }
            .onAppear {
                // 开发预览：--demo-names 滚动到自动合并区
                if CommandLine.arguments.contains("--demo-names") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                        autoMergeScroll.scrollTo("autoMerge", anchor: .top)
                    }
                }
            }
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
        .onAppear {
            // 开发预览：--demo-fuzzy 预选带数字/称谓的说话人
            if CommandLine.arguments.contains("--demo-names"),
               let cand = store.allSpeakerNames.first(where: {
                   $0.contains(where: { $0.isNumber }) || $0.hasPrefix("老") || $0.hasPrefix("小")
               }) ?? store.allSpeakerNames.first {
                selected = cand
                newName = cand
                conflict = nil
            }
        }
    }

    private func speakerRow(_ name: String) -> some View {
        let count = store.recordingCount(forSpeaker: name)
        let on = selected == name
        return Button {
            // 点按只选中（下方会显示相似名建议），再点建议或铅笔才改名
            selected = name
            newName = name
            conflict = nil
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

    /// 自动合并的一行（含声纹校验）
    private func autoMergeRow(_ g: SpeakerNameMatcher.MergeGroup) -> some View {
        let verdicts = SpeakerClustering.verifyMergePlan(g,
                                                           recordings: store.recordings,
                                                           namedPrints: VoiceprintStore.shared.namedPrints)
        // 全部校验通过才算「声纹确认」
        let confirmed = !verdicts.isEmpty && verdicts.allSatisfy(\.isSamePerson)
        let hasSignal = verdicts.contains { $0.distance != nil }

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.merge")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.shared.accent)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        ForEach(g.names, id: \.self) { n in
                            Text(n)
                                .font(.system(size: 10, weight: n == g.canonical ? .bold : .regular))
                                .foregroundStyle(n == g.canonical ? Theme.text(0.9) : Theme.text(0.5))
                        }
                    }
                    Text(String(localized: "统一为「\(g.canonical)」"))
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.4))
                }
                Spacer()
                Button {
                    // 合并前确认：展示影响范围
                    pendingMerge = g
                } label: {
                    Text(String(localized: "合并"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Theme.shared.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            // 声纹校验结果
            if hasSignal {
                ForEach(verdicts, id: \.nameA) { v in
                    HStack(spacing: 4) {
                        Image(systemName: v.isSamePerson ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(v.isSamePerson ? Theme.shared.accent : Color.orange.opacity(0.85))
                        Text("\(v.nameA) ↔ \(v.nameB)：\(v.reason)")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.text(0.5))
                    }
                }
                if confirmed {
                    Label(String(localized: "声纹确认是同一个人"),
                          systemImage: "checkmark.seal.fill")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Theme.shared.accent)
                }
            }

            // 合并影响范围
            let impact = SpeakerClustering.mergeImpact(group: g, recordings: store.recordings)
            if impact.recordingCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.4))
                    Text(String(localized: "影响 \(impact.recordingCount) 条录音 · \(impact.segmentCount) 个段落"))
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.45))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 9))
    }

    /// 执行自动合并：把组内所有名字统一改成规范名（跨所有录音）
    ///
    /// 合并会记入撤销栈，可以一步还原。
    private func applyAutoMerge(_ group: SpeakerNameMatcher.MergeGroup) {
        var changed = 0
        var snapshots: [RecordingStore.SpeakerRenameSnapshot] = []
        for name in group.names where name != group.canonical {
            // 先取逐段快照（改名前），再改名
            let snapshot = store.snapshotSpeakerRenames(from: name, to: group.canonical)
            let n = store.renameSpeakerGlobally(from: name, to: group.canonical)
            if n > 0 {
                changed += n
                snapshots.append(snapshot)
            }
        }
        if !snapshots.isEmpty {
            // 合并成一条撤销记录：oldName 记第一个变体名（用于转写前缀还原）
            var merged = RecordingStore.SpeakerRenameSnapshot(oldName: group.canonical,
                                                              newName: group.canonical)
            merged.items = snapshots.flatMap(\.items)
            // 记录每个变体的原名，便于精确还原转写里的「[名字]」前缀
            merged.variants = group.names.filter { $0 != group.canonical }
            UndoStack.shared.push(title: String(localized: "合并说话人"),
                                  speakerRenames: merged,
                                  group: group.canonical)
        }
        selected = nil
        conflict = nil
        NotificationCenter.default.post(name: .globalSpeakerRenamed,
                                       object: (group.names.joined(separator: "、"), group.canonical, changed))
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
