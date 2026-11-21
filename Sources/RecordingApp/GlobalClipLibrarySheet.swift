import SwiftUI

/// 跨录音片段库：汇总所有录音里收藏的 A-B 片段，勾选后合成一条高光录音。
struct GlobalClipLibrarySheet: View {
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = Theme.shared

    /// 合成成功后回调（父页面用来提示与定位新录音）
    var onCreated: (RecordingStore.Recording) -> Void = { _ in }

    @State private var selected: Set<UUID> = []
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
    private var selectedEntries: [Entry] { allEntries.filter { selected.contains($0.id) } }
    private var selectedDuration: Double { selectedEntries.reduce(0) { $0 + $1.clip.duration } }
    private var selectedRecordingCount: Int { Set(selectedEntries.map(\.recording.id)).count }

    var body: some View {
        ZStack {
            AppCanvasBackground()

            VStack(spacing: 0) {
                header

                Divider().overlay(Theme.cardBorder)

                if allEntries.isEmpty {
                    emptyState
                } else {
                    clipList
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
            Text(String(format: String(localized: "把 %lld 个收藏片段（%lld 条录音）合成一条新录音，约 %@"),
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

    // MARK: - 列表

    private var clipList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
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
                            row(entry)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 10)
        }
    }

    private func row(_ entry: Entry) -> some View {
        let on = selected.contains(entry.id)
        return Button {
            if on { selected.remove(entry.id) } else { selected.insert(entry.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(on ? theme.accent : Theme.text(0.25))

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.clip.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.82))
                        .lineLimit(1)
                    Text("\(formatDuration(entry.clip.start)) – \(formatDuration(entry.clip.end)) · \(formatDuration(entry.clip.duration))")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.text(0.38))
                }

                Spacer(minLength: 6)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Theme.surface(on ? 0.075 : 0.04),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(on ? theme.accent.opacity(0.35) : Theme.hairline,
                                  lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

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
        guard !sources.isEmpty else { return }

        compiling = true
        errorText = nil

        Task {
            do {
                let output = try await ClipCompiler.compile(
                    sources,
                    fileBase: "高光合集-\(Self.fileStampFormatter.string(from: Date()))"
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
