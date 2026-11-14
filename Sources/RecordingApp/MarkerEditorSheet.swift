import SwiftUI

/// 标记点胶囊：时间 + 名称，按分组着色，支持长按编辑。
struct MarkerChip: View {
    let marker: RecordingMarker
    let color: Color
    /// 是否已选中（多选模式）
    var selected: Bool = false
    /// 是否处于多选模式
    var selectionMode: Bool = false
    var onTap: () -> Void = {}
    var onEdit: () -> Void = {}
    var onDelete: () -> Void = {}

    @State private var showMenu = false

    var body: some View {
        HStack(spacing: 5) {
            // 多选模式的勾选框
            if selectionMode {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? color : Theme.text(0.35))
            } else {
                // 分组色点
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }

            Text(formatMarkerTime(marker.time))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)

            if !marker.name.isEmpty {
                Text(marker.name)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.75))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(selected ? color.opacity(0.22) : color.opacity(0.12), in: Capsule())
        .overlay {
            if selected {
                Capsule().strokeBorder(color.opacity(0.6), lineWidth: 1.5)
            }
        }
        .contentShape(Capsule())
        .onTapGesture { onTap() }
        .contextMenu {
            Button { onEdit() } label: {
                Label(String(localized: "重命名 / 分组"), systemImage: "pencil")
            }
            Button(role: .destructive) { onDelete() } label: {
                Label(String(localized: "删除标记"), systemImage: "trash")
            }
        }
        .accessibilityLabel("\(formatMarkerTime(marker.time)) \(marker.name)")
        .accessibilityHint(selectionMode
                           ? String(localized: "点按切换选中")
                           : String(localized: "点击跳转，长按可重命名或删除"))
    }

    private func formatMarkerTime(_ t: Double) -> String {
        let total = Int(t.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// 标记编辑面板：改名 / 选分组 / 调颜色。
struct MarkerEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var marker: RecordingMarker
    let groups: [MarkerGroup]
    var onSave: (RecordingMarker) -> Void

    @State private var name: String = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(String(localized: "编辑标记"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text())
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.text(0.4))
                }
                .buttonStyle(.plain)
            }

            // 时间（只读）
            HStack {
                Text(String(localized: "位置"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.5))
                Spacer()
                Text(String(format: "%02d:%02d", Int(marker.time) / 60, Int(marker.time) % 60))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text(0.8))
            }

            // 名称
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "名称"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.5))
                TextField(String(localized: "给这个标记起个名字…"), text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text())
                    .padding(10)
                    .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 10))
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit { save() }
            }

            // 分组
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "分组"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.5))
                FlowRow(spacing: 6) {
                    // 未分组
                    groupChip(name: "", color: Theme.shared.accent, isOn: marker.group.isEmpty)
                    ForEach(groups) { g in
                        groupChip(name: g.name, color: MarkerPalette.color(at: g.colorIndex),
                                  isOn: marker.group == g.name)
                    }
                }
            }

            // 自定义颜色
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "颜色"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.5))
                HStack(spacing: 10) {
                    // 跟随分组
                    Button {
                        marker.colorIndex = -1
                    } label: {
                        Circle()
                            .strokeBorder(marker.colorIndex == -1 ? Theme.accentHairline : Theme.hairline,
                                              lineWidth: marker.colorIndex == -1 ? 2 : 1)
                            .overlay {
                                Image(systemName: "link")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.text(0.6))
                            }
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "跟随分组颜色"))

                    ForEach(Array(MarkerPalette.names.enumerated()), id: \.offset) { idx, _ in
                        Button {
                            marker.colorIndex = idx
                        } label: {
                            Circle()
                                .fill(MarkerPalette.color(at: idx))
                                .frame(width: 24, height: 24)
                                .overlay {
                                    if marker.colorIndex == idx {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 0)

            // 保存
            HStack {
                Spacer()
                Button { save() } label: {
                    Text(String(localized: "保存"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(Theme.shared.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .frame(minWidth: 320)
        .onAppear {
            name = marker.name
            nameFocused = true
        }
    }

    private func groupChip(name: String, color: Color, isOn: Bool) -> some View {
        Button {
            marker.group = name
        } label: {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(name.isEmpty ? String(localized: "未分组") : name)
                    .font(.system(size: 11, weight: isOn ? .semibold : .regular))
            }
            .foregroundStyle(isOn ? Color.white : Theme.text(0.65))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(isOn ? color : Theme.surface(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func save() {
        var m = marker
        m.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(m)
        dismiss()
    }
}
