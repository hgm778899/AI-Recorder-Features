import SwiftUI

/// 标记时间轴：把某条录音的所有标记按时间排布在一条时间轴上，
/// 按分组着色，可横向滚动查看整条录音的标记分布。
struct MarkerTimelineView: View {
    let markers: [RecordingMarker]
    let duration: Double
    let currentTime: Double
    var onSeek: ((Double) -> Void)?
    var onSelect: ((RecordingMarker) -> Void)?
    /// 拖拽移动标记后的回调（时间 + 新位置）
    var onMove: ((RecordingMarker, Double) -> Void)?
    /// 多选模式下点按标记的回调
    var onToggleSelect: ((RecordingMarker) -> Void)?
    /// 当前是否处于多选模式
    var selectionMode: Bool = false
    /// 已选中的标记 id 集合
    var selectedIDs: Set<String> = []
    /// 玻璃 union 的命名空间（与播放器其他面板共享）
    var glassNamespace: Namespace.ID? = nil

    /// 正在拖拽的标记 id
    @State private var draggingID: String?
    /// 拖拽中的临时位置（秒）
    @State private var dragTime: Double = 0
    /// 拖拽是否生效（超过阈值才认为是拖拽，避免与点击冲突）
    @State private var dragMoved = false

    @ObservedObject private var groupStore = MarkerGroupStore.shared
    @ObservedObject private var theme = Theme.shared

    /// 标记密度太高时按时间桶聚合
    private struct Bucket: Identifiable {
        let id: Int
        let time: Double
        let markers: [RecordingMarker]
    }

    /// 时间桶数量（按宽度自适应）
    private var bucketCount: Int { 40 }

    private var buckets: [Bucket] {
        guard duration > 0, !markers.isEmpty else { return [] }
        let bucketWidth = duration / Double(bucketCount)
        // 先按桶聚合（同一时间段的多个标记叠成一个点）
        var grouped: [Int: [RecordingMarker]] = [:]
        for m in markers {
            let idx = min(bucketCount - 1, max(0, Int(m.time / bucketWidth)))
            grouped[idx, default: []].append(m)
        }
        return grouped.keys.sorted().map { idx in
            let list = grouped[idx] ?? []
            return Bucket(id: idx, time: list.first?.time ?? 0, markers: list)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(String(localized: "标记时间轴"), systemImage: "timeline.selection")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Spacer()
                // 图例
                HStack(spacing: 6) {
                    ForEach(legendGroups, id: \.name) { g in
                        HStack(spacing: 3) {
                            Circle().fill(g.color).frame(width: 5, height: 5)
                            Text(g.name)
                                .font(.system(size: 9))
                                .foregroundStyle(Theme.text(0.45))
                        }
                    }
                }
            }

            // 时间轴
            GeometryReader { geo in
                let w = geo.size.width
                let axisY = geo.size.height / 2

                ZStack(alignment: .leading) {
                    // 轴线
                    Capsule()
                        .fill(Theme.surface(0.12))
                        .frame(height: 2)
                        .frame(maxHeight: .infinity, alignment: .center)

                    // 已播放部分
                    Capsule()
                        .fill(theme.accent.opacity(0.45))
                        .frame(width: w * progressFraction, height: 2)
                        .frame(maxHeight: .infinity, alignment: .center)

                    // 标记点
                    ForEach(buckets) { bucket in
                        let count = bucket.markers.count
                        let isDragging = count == 1 && draggingID == bucket.markers[0].id
                        // 拖拽中的点用临时位置，其余用原位置
                        let posTime = isDragging ? dragTime : bucket.time
                        let px = w * fraction(posTime)
                        let color = color(for: bucket.markers[0])

                        // 竖线
                        Capsule()
                            .fill(color.opacity(isDragging ? 0.9 : 0.5))
                            .frame(width: 1.5)
                            .frame(maxHeight: .infinity)
                            .offset(x: px - 0.75)

                        // 圆点（多标记叠成大点；拖拽中放大高亮；多选时显示选中环）
                        let isSelected = selectionMode && selectedIDs.contains(bucket.markers[0].id)
                        Circle()
                            .fill(color)
                            .frame(width: isDragging ? 14 : (count > 1 ? 11 : 8),
                                   height: isDragging ? 14 : (count > 1 ? 11 : 8))
                            .overlay {
                                if count > 1 && !isDragging {
                                    Text("\(count)")
                                        .font(.system(size: 6, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .overlay {
                                if isSelected {
                                    Circle()
                                        .strokeBorder(Theme.accentHairline, lineWidth: 2)
                                        .frame(width: isDragging ? 20 : 14, height: isDragging ? 20 : 14)
                                } else if isDragging {
                                    Circle()
                                        .strokeBorder(color.opacity(0.5), lineWidth: 2)
                                        .frame(width: 22, height: 22)
                                }
                            }
                            .scaleEffect(isDragging ? 1.12 : (isSelected ? 1.15 : 1))
                            .shadow(color: isDragging ? color.opacity(0.5) : .clear, radius: 6)
                            .offset(x: px - (isDragging ? 7 : (count > 1 ? 5.5 : 4)))
                            .contentShape(Circle())
                            .gesture(
                                DragGesture(minimumDistance: 2)
                                    .onChanged { value in
                                        // 多选模式下不进入拖拽
                                        guard !selectionMode else { return }
                                        guard count == 1, let m = bucket.markers.first else { return }
                                        if draggingID == nil {
                                            draggingID = m.id
                                            dragTime = m.time
                                        }
                                        dragMoved = true
                                        let newTime = fraction(value.location.x) * duration
                                        dragTime = min(max(0, newTime), duration)
                                    }
                                    .onEnded { _ in
                                        guard !selectionMode else { return }
                                        guard count == 1, let m = bucket.markers.first else { return }
                                        let finalTime = min(max(0, dragTime), duration)
                                        let changed = abs(finalTime - m.time) > 0.2
                                        draggingID = nil
                                        if changed {
                                            onMove?(m, finalTime)
                                        } else if !dragMoved {
                                            onSelect?(m)
                                        }
                                        dragMoved = false
                                    }
                            )
                            .onTapGesture {
                                guard draggingID == nil else { return }
                                // 多选模式：点按切换选中
                                if selectionMode {
                                    if let m = bucket.markers.first {
                                        onToggleSelect?(m)
                                    }
                                    return
                                }
                                if count == 1, let m = bucket.markers.first {
                                    onSelect?(m)
                                } else {
                                    onSeek?(bucket.time)
                                }
                            }
                    }

                    // 拖拽时的时间气泡
                    if let did = draggingID,
                       let m = markers.first(where: { $0.id == did }) {
                        let bx = w * fraction(dragTime)
                        VStack(spacing: 2) {
                            Text(formatDuration(dragTime))
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(color(for: m), in: Capsule())
                            Image(systemName: "arrowtriangle.down.fill")
                                .font(.system(size: 6))
                                .foregroundStyle(color(for: m))
                        }
                        .offset(x: min(max(0, bx - 24), w - 48), y: -22)
                        .allowsHitTesting(false)
                    }

                    // 播放头
                    Rectangle()
                        .fill(Theme.surface(0.65))
                        .frame(width: 1.5, height: geo.size.height * 0.7)
                        .offset(x: w * progressFraction - 0.75)
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture().onEnded { value in
                        guard duration > 0 else { return }
                        let frac = min(1, max(0, value.location.x / max(1, geo.size.width)))
                        onSeek?(frac * duration)
                    }
                )
            }
            .frame(height: 34)

            // 时间刻度
            HStack {
                Text(formatDuration(0))
                Spacer()
                Text(formatDuration(duration / 2))
                Spacer()
                Text(formatDuration(duration))
            }
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(Theme.text(0.3))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glass(radius: 18, unionID: "markerTimeline", namespace: glassNamespace)
        .padding(.horizontal, 20)
    }

    // MARK: - 辅助

    private var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, currentTime / duration))
    }

    private func fraction(_ time: Double) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, time / duration))
    }

    /// 标记颜色：分组色优先，其次自定义色，最后主题色
    private func color(for marker: RecordingMarker) -> Color {
        if marker.colorIndex >= 0 { return MarkerPalette.color(at: marker.colorIndex) }
        let gi = groupStore.colorIndex(of: marker.group)
        if gi >= 0 { return MarkerPalette.color(at: gi) }
        return theme.accent
    }

    /// 一个桶里多个标记时取第一个的颜色
    private func color(for bucket: Bucket) -> Color {
        color(for: bucket.markers.first!)
    }

    /// 图例分组（按出现顺序去重）
    private struct LegendItem {
        let name: String
        let color: Color
    }

    private var legendGroups: [LegendItem] {
        var seen = Set<String>()
        var out: [LegendItem] = []
        for m in markers {
            let key = m.group.isEmpty ? "__ungrouped__" : m.group
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            out.append(LegendItem(name: m.group.isEmpty ? String(localized: "未分组") : m.group,
                                  color: color(for: m)))
        }
        return out
    }
}
