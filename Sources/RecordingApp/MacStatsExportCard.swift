#if os(macOS)
import SwiftUI

/// 导出卡片使用的趋势点（统计页可传入按天/按周聚合后的结果）
struct StatsExportTrendPoint: Identifiable {
    let date: Date
    let value: Int
    var id: Date { date }
}

/// 统计页导出卡片：为分享/归档单独排版，不依赖屏幕截图。
struct MacStatsExportCard: View {
    let recordings: [RecordingStore.Recording]
    /// 未筛选的全量录音，用于导出时仍展示完整主题分布
    var allRecordings: [RecordingStore.Recording]? = nil
    /// 当前筛选条件（仅用于标题标注）
    var filterLabel: String? = nil
    let rangeDays: Int
    let trendMode: String
    /// 自定义范围的标题（nil = 最近 N 天）
    var rangeLabel: String? = nil
    /// 外部传入的趋势点；nil 时按 rangeDays 自行计算
    var externalTrendPoints: [StatsExportTrendPoint]? = nil
    let isLight: Bool
    let accent: Color

    private var totalDuration: TimeInterval {
        recordings.reduce(0) { $0 + $1.duration }
    }

    private var totalWords: Int {
        recordings.reduce(0) { $0 + ($1.transcript?.count ?? 0) }
    }

    private var transcribed: Int {
        recordings.filter { !($0.transcript?.isEmpty ?? true) }.count
    }

    private var totalBytes: Int64 {
        recordings.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    private var tagStats: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for rec in (allRecordings ?? recordings) {
            for tag in rec.tags { counts[tag, default: 0] += 1 }
        }
        return counts.sorted {
            $0.value == $1.value
                ? $0.key.localizedStandardCompare($1.key) == .orderedAscending
                : $0.value > $1.value
        }.map { (name: $0.key, count: $0.value) }
    }

    private var trendPoints: [(date: Date, value: Int)] {
        if let externalTrendPoints {
            return externalTrendPoints.map { ($0.date, $0.value) }
        }
        let cal = Calendar.current
        return (0..<rangeDays).reversed().compactMap { offset in
            guard let day = cal.date(byAdding: .day, value: -offset, to: Date()) else { return nil }
            let items = recordings.filter { cal.isDate($0.createdAt, inSameDayAs: day) }
            if trendMode == "count" {
                return (cal.startOfDay(for: day), items.count)
            }
            let minutes = Int((items.reduce(0.0) { $0 + $1.duration } / 60).rounded())
            return (cal.startOfDay(for: day), minutes)
        }
    }

    private var pageColor: Color {
        isLight ? Color(red: 0.965, green: 0.965, blue: 0.972)
                : Color(red: 0.055, green: 0.055, blue: 0.065)
    }

    private var cardColor: Color {
        isLight ? .white : Color(red: 0.098, green: 0.098, blue: 0.112)
    }

    private var textColor: Color {
        isLight ? Color(red: 0.09, green: 0.09, blue: 0.11) : .white
    }

    private var borderColor: Color {
        isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            metrics
            trend
            HStack(alignment: .top, spacing: 16) {
                tags
                storage
                Spacer(minLength: 0)
            }
            footer
        }
        .padding(28)
        .frame(width: 900)
        .background(pageColor)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("录音统计")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(textColor)
                HStack(spacing: 4) {
                    Text((rangeLabel ?? String(format: String(localized: "最近 %lld 天"), rangeDays))
                         + " · "
                         + (trendMode == "count" ? String(localized: "按条数")
                                                 : String(localized: "按时长")))
                    if let filterLabel {
                        Text("·")
                        Text(String(format: String(localized: "筛选：%@"), filterLabel))
                            .foregroundStyle(accent.opacity(0.8))
                    }
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(textColor.opacity(0.42))
            }
            Spacer(minLength: 12)
            Text(Date().formatted(.dateTime.year().month().day()))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(textColor.opacity(0.3))
        }
    }

    private var metrics: some View {
        HStack(spacing: 0) {
            metric("\(recordings.count)", "条录音")
            divider
            metric(formatDuration(totalDuration), "总时长", mono: true)
            divider
            metric("\(totalWords)", "总字数", mono: true)
            divider
            metric("\(transcribed)/\(recordings.count)", "已转写", mono: true)
            divider
            metric(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file),
                   "占用", mono: true)
        }
        .padding(.vertical, 18)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var divider: some View {
        Rectangle().fill(borderColor).frame(width: 1, height: 32)
    }

    private func metric(_ value: String, _ label: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 22, weight: .semibold,
                              design: mono ? .monospaced : .rounded))
                .monospacedDigit()
                .foregroundStyle(textColor)
            Text(LocalizedStringKey(label))
                .font(.system(size: 9))
                .foregroundStyle(textColor.opacity(0.38))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 18)
    }

    private var trend: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("录音趋势")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(textColor.opacity(0.75))

            let points = trendPoints
            let peak = max(points.map(\.value).max() ?? 0, 1)
            let labelStep = max(1, Int(ceil(Double(points.count) / 8.0)))
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                    VStack(spacing: 3) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(accent.opacity(index == points.count - 1 ? 0.85 : 0.45))
                            .frame(height: max(2, CGFloat(point.value) / CGFloat(peak) * 90))
                        Text(index % labelStep == 0
                             ? point.date.formatted(.dateTime.month().day())
                             : "")
                            .font(.system(size: 7, design: .monospaced))
                            .foregroundStyle(textColor.opacity(0.25))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 112)
        }
        .padding(18)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var tags: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("主题分布")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(textColor.opacity(0.75))

            if tagStats.isEmpty {
                Text("还没有标签")
                    .font(.system(size: 10))
                    .foregroundStyle(textColor.opacity(0.3))
            } else {
                let peak = max(tagStats.first?.count ?? 1, 1)
                ForEach(tagStats.prefix(6), id: \.name) { item in
                    HStack(spacing: 8) {
                        Text(item.name)
                            .font(.system(size: 10))
                            .foregroundStyle(textColor.opacity(0.65))
                            .lineLimit(1)
                            .frame(width: 90, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(textColor.opacity(0.08))
                                Capsule()
                                    .fill(accent.opacity(0.6))
                                    .frame(width: max(3, geo.size.width * CGFloat(item.count) / CGFloat(peak)))
                            }
                        }
                        .frame(height: 5)
                        Text("\(item.count)")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(textColor.opacity(0.4))
                            .frame(width: 18, alignment: .trailing)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var storage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("存储")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(textColor.opacity(0.75))
            Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(textColor)
            Text("\(recordings.count) 个文件")
                .font(.system(size: 9))
                .foregroundStyle(textColor.opacity(0.32))
        }
        .padding(18)
        .frame(width: 240, alignment: .topLeading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text("AI录音")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(textColor.opacity(0.4))
            Text("· 本地优先 · 仅存本机")
                .font(.system(size: 9))
                .foregroundStyle(textColor.opacity(0.25))
            Spacer(minLength: 0)
        }
    }
}
#endif
