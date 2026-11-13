import SwiftUI

/// 纠错历史时间线：把每次合并/拆分按时间排成一条线，直观看出改了什么。
struct ClusterEditTimelineView: View {
    /// 历史条目
    let edits: [ClusterEditHistory.Edit]
    /// 当前筛选的类型（nil = 全部）
    @Binding var filter: ClusterEditHistory.Edit.Kind?
    /// 点击某条（回滚）
    var onSelect: (ClusterEditHistory.Edit) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 类型筛选
            filterBar

            let shown = filtered
            if shown.isEmpty {
                Text(edits.isEmpty
                     ? String(localized: "还没有纠错记录")
                     : String(localized: "该类型下没有记录"))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.35))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { idx, edit in
                        timelineRow(edit, isFirst: idx == 0, isLast: idx == shown.count - 1)
                    }
                }
            }
        }
    }

    /// 筛选后的条目
    private var filtered: [ClusterEditHistory.Edit] {
        guard let f = filter else { return edits }
        return edits.filter { $0.kind == f }
    }

    /// 类型筛选条
    private var filterBar: some View {
        HStack(spacing: 5) {
            filterChip(title: String(localized: "全部"), kind: nil)
            ForEach(ClusterEditHistory.Edit.Kind.allCases, id: \.rawValue) { k in
                filterChip(title: kindTitle(k), kind: k)
            }
            Spacer(minLength: 0)
        }
    }

    private func filterChip(title: String, kind: ClusterEditHistory.Edit.Kind?) -> some View {
        let on = filter == kind
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { filter = kind }
        } label: {
            HStack(spacing: 3) {
                if let kind {
                    Image(systemName: icon(for: kind))
                        .font(.system(size: 8, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 10, weight: on ? .semibold : .regular))
            }
            .foregroundStyle(on ? Color.white : Theme.text(0.55))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(on ? Theme.shared.accent : Theme.surface(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 类型标题
    private func kindTitle(_ kind: ClusterEditHistory.Edit.Kind) -> String {
        switch kind {
        case .merge: return String(localized: "合并")
        case .split: return String(localized: "拆分")
        case .rename: return String(localized: "改名")
        }
    }

    private func timelineRow(_ edit: ClusterEditHistory.Edit,
                             isFirst: Bool,
                             isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 9) {
            // 左侧节点 + 连线
            VStack(spacing: 0) {
                // 上半段线
                Rectangle()
                    .fill(isFirst ? Color.clear : Theme.surface(0.15))
                    .frame(width: 1.5, height: 8)
                // 节点
                ZStack {
                    Circle()
                        .fill(nodeColor(edit).opacity(0.16))
                        .frame(width: 20, height: 20)
                    Image(systemName: icon(for: edit.kind))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(nodeColor(edit))
                }
                // 下半段线
                Rectangle()
                    .fill(isLast ? Color.clear : Theme.surface(0.15))
                    .frame(width: 1.5, height: 8)
            }
            .frame(width: 20)

            // 内容
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(edit.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.85))
                        .lineLimit(1)
                    Spacer()
                    Text(edit.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.38))
                }
                // 影响范围
                HStack(spacing: 6) {
                    Text(String(localized: "影响 \(affectedCount(edit)) 个分组"))
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.45))
                    Spacer()
                    Button {
                        onSelect(edit)
                    } label: {
                        Text(String(localized: "回滚"))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Theme.shared.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Theme.shared.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 10)
        }
    }

    /// 该次纠错影响的分组数
    private func affectedCount(_ edit: ClusterEditHistory.Edit) -> Int {
        max(edit.beforeClusters.count, edit.afterClusters.count)
    }

    /// 节点颜色（按操作类型）
    private func nodeColor(_ edit: ClusterEditHistory.Edit) -> Color {
        switch edit.kind {
        case .merge: return Theme.shared.accent
        case .split: return Color.orange.opacity(0.9)
        case .rename: return Theme.shared.accent2
        }
    }

    /// 操作类型图标
    private func icon(for kind: ClusterEditHistory.Edit.Kind) -> String {
        switch kind {
        case .merge: return "arrow.triangle.merge"
        case .split: return "scissors"
        case .rename: return "pencil"
        }
    }
}
