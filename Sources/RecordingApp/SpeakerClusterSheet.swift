import SwiftUI

/// 跨录音声纹聚类面板：预览聚类结果，确认后统一重命名所有录音里的说话人。
struct SpeakerClusterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: RecordingStore

    @State private var result: SpeakerClustering.Result?
    @State private var errorText: String?
    @State private var isBusy = false
    @State private var threshold: Double = 0.28
    /// 是否把聚类结果写回所有录音
    @State private var applyOnConfirm = true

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
            }

            // 该人出现在哪些录音里
            FlowRow(spacing: 5) {
                ForEach(c.samples.prefix(10), id: \.id) { s in
                    Text(s.rawSpeaker)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.6))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.surface(0.07), in: Capsule())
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

    /// 执行聚类
    private func run() {
        isBusy = true
        errorText = nil
        let recordings = store.recordings
        let prints = VoiceprintStore.shared.namedPrints
        let t = threshold
        Task.detached(priority: .userInitiated) {
            do {
                let r = try SpeakerClustering.analyze(recordings: recordings,
                                                     namedPrints: prints,
                                                     threshold: t)
                await MainActor.run {
                    self.result = r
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

    /// 把聚类结果写回所有录音
    private func apply() {
        guard let r = result else { return }
        var changed = 0
        for rec in store.recordings {
            var segments = rec.segments
            var touched = false
            for i in segments.indices {
                guard let spk = segments[i].speaker else { continue }
                let key = SpeakerClustering.Result.key(rec.id, spk)
                if let newName = r.mapping[key], newName != spk {
                    segments[i].speaker = newName
                    touched = true
                }
            }
            if touched {
                store.setTranscript(rec.transcript ?? "", segments: segments, for: rec)
                changed += 1
            }
        }
        dismiss()
        NotificationCenter.default.post(name: .speakerClusterApplied, object: changed)
    }
}

extension Notification.Name {
    static let speakerClusterApplied = Notification.Name("speaker.clusterApplied")
}
