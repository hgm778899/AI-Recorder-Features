import SwiftUI
import UniformTypeIdentifiers

/// 跨录音声纹聚类面板：预览聚类结果，确认后统一重命名所有录音里的说话人。
struct SpeakerClusterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: RecordingStore

    @State private var result: SpeakerClustering.Result?
    /// 增量更新结果（本次新增的说话人）
    @State private var incremental: SpeakerClustering.IncrementalResult?
    @State private var errorText: String?
    /// 操作成功的提示（如写入通讯录）
    @State private var exportNote: String?
    /// 是否展开纠错历史
    @State private var showEditHistory = false
    /// 是否在导入纠错历史
    @State private var importingHistory = false
    @ObservedObject private var editHistory = ClusterEditHistory.shared
    @State private var isBusy = false
    @State private var threshold: Double = 0.28
    /// 是否把聚类结果写回所有录音
    @State private var applyOnConfirm = true
    /// 导出格式
    private enum ExportFormat { case vcf, csv }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 说明
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "把不同录音里的「说话人1、说话人2…」按声纹归并成同一个人。"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.6))
                        Text(String(localized: "已注册过真实姓名的声纹会作为锚点，优先归到对应的人。"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.4))
                    }

                    // 阈值
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(String(localized: "严格程度"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.text(0.6))
                            Spacer()
                            Text(String(format: "%.2f", threshold))
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.shared.accent)
                        }
                        Slider(value: $threshold, in: 0.10...0.50, step: 0.02) {
                            Text(String(localized: "阈值"))
                        }
                        .tint(Theme.shared.accent)
                        .onChange(of: threshold) { _, _ in run() }
                        HStack {
                            Text(String(localized: "宽松（容易合并）"))
                            Spacer()
                            Text(String(localized: "严格（不易合并）"))
                        }
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.35))
                    }
                    .padding(12)
                    .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 12))

                    if isBusy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(String(localized: "正在提取声纹特征…"))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.text(0.55))
                        }
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.6))
                    }
                    if let exportNote {
                        Label(exportNote, systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.shared.accent)
                    }

                    // 增量信息
                    if let inc = incremental {
                        HStack(spacing: 6) {
                            Image(systemName: inc.hasChanges ? "sparkles" : "checkmark.circle")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.shared.accent)
                            Text(inc.hasChanges
                                 ? String(localized: "本次新增 \(inc.newAssignments.count) 个说话人归入 \(inc.newClusterNames.count) 个新分组")
                                 : String(localized: "所有说话人已归组，没有新增"))
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.text(0.55))
                            Spacer()
                        }
                        .padding(9)
                        .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 9))
                    }

                    // 纠错历史
                    if editHistory.hasHistory {
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) { showEditHistory.toggle() }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: showEditHistory ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                    Image(systemName: "clock.arrow.circlepath")
                                        .font(.system(size: 10))
                                    Text(String(localized: "纠错历史（\(editHistory.edits.count)）"))
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(Theme.shared.accent)
                            }
                            .buttonStyle(.plain)

                            // 跨会话合并
                            Button {
                                editHistory.mergeArchived()
                                showLocalNote(String(localized: "已合并各会话的纠错记录"))
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.triangle.merge")
                                        .font(.system(size: 9))
                                    Text(String(localized: "合并历史"))
                                        .font(.system(size: 10, weight: .medium))
                                }
                                .foregroundStyle(Theme.text(0.55))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Theme.surface(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(String(localized: "合并其它会话里的纠错记录"))

                            Spacer(minLength: 0)

                            // 导出 / 导入
                            Button {
                                exportHistory()
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.shared.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Theme.shared.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(String(localized: "导出纠错历史"))

                            Button {
                                importingHistory = true
                            } label: {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.shared.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Theme.shared.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(String(localized: "导入纠错历史"))

                            if showEditHistory {
                                ForEach(editHistory.edits.reversed()) { edit in
                                    HStack(spacing: 6) {
                                        Image(systemName: icon(for: edit.kind))
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.text(0.45))
                                        Text(edit.title)
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.text(0.7))
                                            .lineLimit(1)
                                        Spacer()
                                        Button {
                                            rollback(edit)
                                        } label: {
                                            Text(String(localized: "回滚"))
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(Color.white)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(Theme.text(0.55), in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                        .padding(10)
                        .background(Theme.surface(0.03), in: RoundedRectangle(cornerRadius: 11))
                    }

                    // 聚类结果
                    if let r = result {
                        if r.clusters.isEmpty {
                            Text(String(localized: "没有可聚类的说话人"))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.text(0.4))
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(String(localized: "识别出 \(r.clusters.count) 个人"))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.text(0.8))

                                ForEach(r.clusters) { c in
                                    clusterCard(c)
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle(String(localized: "跨录音声纹聚类"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            exportContacts(.vcf)
                        } label: {
                            Label(String(localized: "导出为通讯录（vCard）"), systemImage: "person.crop.circle.badge.plus")
                        }
                        Button {
                            exportContacts(.csv)
                        } label: {
                            Label(String(localized: "导出为 CSV 清单"), systemImage: "tablecells")
                        }
                        Divider()
                        Button {
                            writeToContacts()
                        } label: {
                            Label(String(localized: "写入系统通讯录"), systemImage: "person.crop.circle.badge.checkmark")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.shared.accent)
                    }
                    .disabled(result == nil || result!.clusters.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "应用")) { apply() }
                        .disabled(result == nil || result!.clusters.isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #else
        .presentationDetents([.large])
        #endif
        .onAppear { run() }
        .fileImporter(isPresented: $importingHistory, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                do {
                    let n = try editHistory.importFile(url)
                    showLocalNote(String(localized: "已导入 \(n) 条纠错记录"))
                } catch {
                    showLocalNote(error.localizedDescription)
                }
            case .failure(let err):
                showLocalNote(err.localizedDescription)
            }
        }
    }

    private func clusterCard(_ c: SpeakerClustering.Cluster) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(c.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text(0.9))
                Spacer()
                Text(String(localized: "\(c.recordingCount) 条录音 · \(c.sampleCount) 个样本"))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.4))
                // 合并：与其它簇合并
                Menu {
                    ForEach(Array((result?.clusters ?? []).enumerated()), id: \.element.id) { idx, other in
                        if other.id != c.id {
                            Button {
                                mergeInto(clusterID: c.id, otherID: other.id)
                            } label: {
                                Label(String(localized: "并入「\(other.name)」"), systemImage: "arrow.triangle.merge")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.triangle.merge")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.shared.accent)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "把这个人并入另一个分组"))
            }

            // 该人出现在哪些录音里（点按可拆出）
            FlowRow(spacing: 5) {
                ForEach(c.samples.prefix(10), id: \.id) { s in
                    Button {
                        splitOut(sample: s, from: c)
                    } label: {
                        HStack(spacing: 3) {
                            Text(s.rawSpeaker)
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.text(0.6))
                            Image(systemName: "scissors")
                                .font(.system(size: 7))
                                .foregroundStyle(Theme.text(0.35))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.surface(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "把这个说话人拆成单独一组"))
                }
                if c.sampleCount > 10 {
                    Text(String(localized: "+\(c.sampleCount - 10)"))
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.4))
                }
            }
        }
        .padding(11)
        .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    /// 导出纠错历史
    private func exportHistory() {
        do {
            let url = try editHistory.writeExportFile()
            #if os(iOS)
            let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }.first?.windows.first?
                .rootViewController?.present(vc, animated: true)
            #elseif os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            #endif
        } catch {
            showLocalNote(error.localizedDescription)
        }
    }

    /// 把一个簇并入另一个
    private func mergeInto(clusterID: UUID, otherID: UUID) {
        guard let list = result?.clusters,
              let i = list.firstIndex(where: { $0.id == clusterID }),
              let j = list.firstIndex(where: { $0.id == otherID }) else { return }
        let before = list
        let merged = mergeClusters(list, intoIndex: j, fromIndex: i)
        result = SpeakerClustering.Result(clusters: merged, mapping: result?.mapping ?? [:])

        // 记录纠错历史（可回滚）
        let fromName = list[i].name
        let toName = list[j].name
        editHistory.record(kind: .merge,
                           title: String(localized: "把「\(fromName)」并入「\(toName)」"),
                           before: before,
                           after: merged)
        showLocalNote(String(localized: "已合并分组"))
    }

    /// 把一个说话人拆出来单独成组
    private func splitOut(sample: SpeakerClustering.Sample, from c: SpeakerClustering.Cluster) {
        guard let list = result?.clusters,
              let idx = list.firstIndex(where: { $0.id == c.id }) else { return }
        let before = list
        let (newList, newName) = SpeakerClustering.split(clusters: list,
                                                        clusterIndex: idx,
                                                        sampleID: sample.id)
        result = SpeakerClustering.Result(clusters: newList, mapping: result?.mapping ?? [:])

        // 记录纠错历史（可回滚）
        editHistory.record(kind: .split,
                           title: String(localized: "从「\(c.name)」拆出「\(newName)」"),
                           before: before,
                           after: newList)
        showLocalNote(String(localized: "已拆出「\(newName)」"))
    }

    /// 回滚一次纠错
    private func rollback(_ edit: ClusterEditHistory.Edit) {
        guard let restored = editHistory.rollback(edit) else { return }
        result = SpeakerClustering.Result(clusters: restored, mapping: result?.mapping ?? [:])
        showLocalNote(String(localized: "已回滚「\(edit.title)」"))
    }

    /// 合并两个簇（就地修改）
    private func mergeClusters(_ list: [SpeakerClustering.Cluster],
                               intoIndex: Int,
                               fromIndex: Int) -> [SpeakerClustering.Cluster] {
        var clusters = list
        guard clusters.indices.contains(intoIndex), clusters.indices.contains(fromIndex),
              intoIndex != fromIndex else { return clusters }
        let target = clusters[intoIndex]
        let source = clusters[fromIndex]
        var merged = target
        merged.samples = target.samples + source.samples
        merged.centroid = SpeakerClustering.centroid(of: merged.samples)
        clusters[intoIndex] = merged
        clusters.remove(at: fromIndex)
        return clusters
    }

    /// 显示本地提示
    private func showLocalNote(_ text: String) {
        exportNote = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if exportNote == text { exportNote = nil }
        }
    }

    /// 操作类型对应图标
    private func icon(for kind: ClusterEditHistory.Edit.Kind) -> String {
        switch kind {
        case .merge: return "arrow.triangle.merge"
        case .split: return "scissors"
        case .rename: return "pencil"
        }
    }

    /// 执行聚类（增量：只处理未分配的说话人）
    private func run() {
        isBusy = true
        errorText = nil
        let recordings = store.recordings
        let prints = VoiceprintStore.shared.namedPrints
        let t = threshold
        let existing = ClusterState.load()
        Task.detached(priority: .userInitiated) {
            do {
                let inc = try SpeakerClustering.updateIncrementally(recordings: recordings,
                                                                     state: existing,
                                                                     namedPrints: prints,
                                                                     threshold: t)
                let clusters = SpeakerClustering.clusters(from: inc.state)
                await MainActor.run {
                    self.incremental = inc
                    self.result = SpeakerClustering.Result(clusters: clusters,
                                                          mapping: Self.mapping(from: inc.state))
                    self.isBusy = false
                }
            } catch {
                await MainActor.run {
                    self.errorText = error.localizedDescription
                    self.isBusy = false
                }
            }
        }
    }

    /// 从状态生成 (录音id, 原名) → 统一名 的映射
    private static func mapping(from state: ClusterState) -> [String: String] {
        var map: [String: String] = [:]
        for c in state.clusters {
            for m in c.members {
                map[ClusterState.memberKey(recordingID: m.recordingID, speaker: m.rawSpeaker)] = c.name
            }
        }
        return map
    }

    /// 写入系统通讯录
    private func writeToContacts() {
        guard let r = result else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let res = try await ContactsWriter.write(clusters: r.clusters)
                let msg: String
                if res.skipped > 0 {
                    msg = String(localized: "已写入 \(res.written) 人到通讯录，跳过 \(res.skipped) 个已存在")
                } else {
                    msg = String(localized: "已写入 \(res.written) 人到通讯录")
                }
                await MainActor.run {
                    self.errorText = nil
                    self.exportNote = msg
                }
            } catch {
                await MainActor.run {
                    self.errorText = error.localizedDescription
                }
            }
        }
    }

    /// 导出聚类结果为联系人
    private func exportContacts(_ format: ExportFormat) {
        guard let r = result else { return }
        do {
            let url: URL
            switch format {
            case .vcf:
                url = try ContactExporter.write(clusters: r.clusters)
            case .csv:
                url = try ContactExporter.writeCSV(clusters: r.clusters)
            }
            shareFile(url)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func shareFile(_ url: URL) {
        #if os(iOS)
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first?.windows.first?
            .rootViewController?.present(vc, animated: true)
        #elseif os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }

    /// 把聚类结果写回所有录音，并保存聚类状态（供下次增量更新）
    private func apply() {
        guard let inc = incremental else { return }
        var changed = 0
        for rec in store.recordings {
            var segments = rec.segments
            var touched = false
            for i in segments.indices {
                guard let spk = segments[i].speaker else { continue }
                let key = ClusterState.memberKey(recordingID: rec.id, speaker: spk)
                if let newName = inc.state.clusters
                    .first(where: { c in c.members.contains {
                        ClusterState.memberKey(recordingID: $0.recordingID, speaker: $0.rawSpeaker) == key } })?.name,
                   newName != spk {
                    segments[i].speaker = newName
                    touched = true
                }
            }
            if touched {
                store.setTranscript(rec.transcript ?? "", segments: segments, for: rec)
                changed += 1
            }
        }
        // 保存聚类状态 → 下次只处理新说话人
        inc.state.save()
        dismiss()
        NotificationCenter.default.post(name: .speakerClusterApplied, object: changed)
    }
}

extension Notification.Name {
    static let speakerClusterApplied = Notification.Name("speaker.clusterApplied")
}
