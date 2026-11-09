import SwiftUI

/// v3.0 首页仪表盘：问候 + 快速录音 + 概览 + 最近录音。
struct HomeView: View {
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var recorder: AudioRecorder
    @ObservedObject private var theme = Theme.shared
    var onRecord: () -> Void = {}
    var onOpenList: () -> Void = {}

    @State private var opened: RecordingStore.Recording?
    @State private var showSettings = false

    private var recent: [RecordingStore.Recording] {
        Array(store.recordings.prefix(5))
    }
    private var totalDuration: TimeInterval {
        store.recordings.reduce(0) { $0 + $1.duration }
    }
    private var transcribedCount: Int {
        store.recordings.filter { ($0.transcript ?? "").isEmpty == false }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                recordCTA
                statsRow
                if !recent.isEmpty { recentSection }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .sheet(item: $opened) { rec in
            PlayerView(recording: rec).environmentObject(store)
        }
    }

    // MARK: - 头部问候
    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(greeting)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                Text(dateText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Spacer()
            // 设置入口（醒目渐变按钮）
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(theme.gradient, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .a11y("设置")
            .sheet(isPresented: $showSettings) {
                SettingsView().environmentObject(store).environmentObject(recorder)
            }
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        switch h {
        case 5..<12:  return String(localized: "早上好")
        case 12..<18: return String(localized: "下午好")
        default:      return String(localized: "晚上好")
        }
    }
    private var dateText: String {
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = "M月d日 EEEE"
        return f.string(from: Date())
    }

    // MARK: - 快速录音 CTA
    private var recordCTA: some View {
        Button(action: onRecord) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(.white.opacity(0.18)).frame(width: 52, height: 52)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(recorder.isRecording ? String(localized: "正在录音…") : String(localized: "开始录音"))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text(String(localized: "支持方言 · 实时字幕 · AI 纪要"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(16)
            .background(theme.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: theme.accent.opacity(0.4), radius: 14, y: 6)
        }
        .buttonStyle(.plain)
        .a11y("开始录音")
    }

    // MARK: - 概览三卡
    private var statsRow: some View {
        HStack(spacing: 10) {
            statChip(value: "\(store.recordings.count)", label: String(localized: "录音"), icon: "mic.fill")
            statChip(value: shortDuration(totalDuration), label: String(localized: "时长"), icon: "clock.fill")
            statChip(value: "\(transcribedCount)", label: String(localized: "已转写"), icon: "text.quote")
        }
    }
    private func statChip(value: String, label: String, icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(theme.accent)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glass(radius: 16)
    }

    // MARK: - 最近录音
    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "最近录音"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onOpenList) {
                    Text(String(localized: "全部"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }
            ForEach(recent) { rec in
                Button { opened = rec } label: { recentCard(rec) }
                    .buttonStyle(.plain)
            }
        }
    }
    private func recentCard(_ rec: RecordingStore.Recording) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.accent.opacity(0.18))
                    .frame(width: 44, height: 44)
                Image(systemName: (rec.transcript ?? "").isEmpty ? "waveform" : "text.alignleft")
                    .font(.system(size: 16))
                    .foregroundStyle(theme.accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(rec.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(shortDuration(rec.duration)) · \(relativeDate(rec.createdAt))")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Spacer()
            if let mood = rec.mood { Text(mood).font(.system(size: 14)) }
            Image(systemName: "chevron.right")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.3))
        }
        .padding(12)
        .glass(radius: 16)
    }

    // MARK: - 工具
    private func shortDuration(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60
        if m >= 60 { return "\(m / 60)h\(m % 60)m" }
        return m > 0 ? "\(m)m\(s)s" : "\(s)s"
    }
    private func relativeDate(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale.current
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }
}