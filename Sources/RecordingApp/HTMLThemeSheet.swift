import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// HTML 导出主题选择：主色 / 背景 / 强制浅色。
struct HTMLThemeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var theme: SearchResultExporter.HTMLTheme

    @ObservedObject private var themeStore = HTMLThemeStore.shared
    /// 预设名称输入
    @State private var presetNameDraft = ""
    /// 正在重命名的预设
    @State private var editingPreset: HTMLThemeStore.Preset?
    /// 是否在导入预设
    @State private var importingPresets = false
    /// 操作提示
    @State private var note: String?

    /// 导出预设到文件
    private func exportPresets() {
        do {
            let url = try themeStore.writeExportFile()
            #if os(iOS)
            let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }.first?.windows.first?
                .rootViewController?.present(vc, animated: true)
            #elseif os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            #endif
        } catch {
            note = error.localizedDescription
        }
    }

    /// 保存当前主题为预设
    private func savePreset() {
        let name = presetNameDraft.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        themeStore.save(name: name, theme: theme)
        presetNameDraft = ""
        note = String(localized: "已保存预设「\(name)」")
    }

    /// 可选主题色（跟随 App 的 17 色板）
    private let colorOptions = Theme.presets

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "已保存的预设")) {
                    if themeStore.presets.isEmpty {
                        Text(String(localized: "还没有保存的预设"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.4))
                    } else {
                        ForEach(themeStore.presets) { preset in
                            HStack(spacing: 9) {
                                // 缩略图预览
                                HTMLThemeThumbnail(theme: preset.theme, size: 62)

                                Button {
                                    theme = preset.theme
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(Color(hex: preset.theme.accent) ?? .blue)
                                                .frame(width: 8, height: 8)
                                            Text(preset.name)
                                                .font(.system(size: 13))
                                                .foregroundStyle(Theme.text(0.85))
                                        }
                                        Text(String(localized: "点击应用这个预设"))
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.text(0.4))
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(String(localized: "应用这个预设"))

                                Button {
                                    editingPreset = preset
                                    presetNameDraft = preset.name
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.text(0.45))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    themeStore.remove(preset)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.text(0.4))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField(String(localized: "预设名称"), text: $presetNameDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text())
                            .padding(8)
                            .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                            .onSubmit { savePreset() }
                        Button { savePreset() } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(Theme.shared.accent, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(presetNameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.top, 2)

                    HStack(spacing: 8) {
                        Button { exportPresets() } label: {
                            Label(String(localized: "导出预设"), systemImage: "square.and.arrow.up")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.shared.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Theme.shared.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)

                        Button { importingPresets = true } label: {
                            Label(String(localized: "导入预设"), systemImage: "square.and.arrow.down")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.shared.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Theme.shared.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section(String(localized: "主色")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
                        ForEach(colorOptions, id: \.name) { p in
                            let rgb = Theme.paletteRGB(for: p.name)
                            let hex = String(format: "#%02X%02X%02X",
                                             Int(rgb.r * 255), Int(rgb.g * 255), Int(rgb.b * 255))
                            let on = theme.accent.uppercased() == hex
                            Button {
                                theme.accent = hex
                            } label: {
                                Circle()
                                    .fill(Color(red: rgb.r, green: rgb.g, blue: rgb.b))
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        if on {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .overlay(Circle().strokeBorder(Theme.text(0.15), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(p.label)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Toggle(String(localized: "在文件里放深色/浅色切换按钮"), isOn: $theme.showToggleButton)
                    Toggle(String(localized: "强制浅色（不跟随系统）"), isOn: $theme.forceLight)
                    Toggle(String(localized: "自定义背景色"), isOn: Binding(
                        get: { !theme.background.isEmpty },
                        set: { on in theme.background = on ? "#FFFFFF" : "" }
                    ))
                    if !theme.background.isEmpty {
                        ColorPicker(String(localized: "背景色"), selection: Binding(
                            get: { Color(hex: theme.background) ?? .white },
                            set: { c in theme.background = c.hexString ?? "" }
                        ))
                    }
                }

                Section(String(localized: "文字色")) {
                    Toggle(String(localized: "自定义文字色"), isOn: Binding(
                        get: { !theme.foreground.isEmpty },
                        set: { on in theme.foreground = on ? "#1A1A1F" : "" }
                    ))
                    if !theme.foreground.isEmpty {
                        ColorPicker(String(localized: "文字色"), selection: Binding(
                            get: { Color(hex: theme.foreground) ?? .black },
                            set: { c in theme.foreground = c.hexString ?? "" }
                        ))
                    }
                }

                Section {
                    // 预览
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "预览"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.text(0.45))
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color(hex: theme.accent) ?? .blue)
                                .frame(width: 40, height: 18)
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color(hex: theme.background) ?? .white)
                                .frame(width: 40, height: 18)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.surface(0.2), lineWidth: 1))
                            Text(String(localized: "导出文件会使用这套配色"))
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.text(0.45))
                        }
                    }
                }

                Section(String(localized: "排版")) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(String(localized: "圆角"))
                                .font(.system(size: 11))
                            Spacer()
                            Text("\(theme.radius) px")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.shared.accent)
                        }
                        Slider(value: Binding(
                            get: { Double(theme.radius) },
                            set: { theme.radius = Int($0) }
                        ), in: 0...28, step: 2)
                        .tint(Theme.shared.accent)

                        HStack {
                            Text(String(localized: "字号"))
                                .font(.system(size: 11))
                            Spacer()
                            Text("\(theme.fontSize) px")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.shared.accent)
                        }
                        Slider(value: Binding(
                            get: { Double(theme.fontSize) },
                            set: { theme.fontSize = Int($0) }
                        ), in: 11...22, step: 1)
                        .tint(Theme.shared.accent)
                    }
                }

                Section {
                    // 自定义 CSS 变量
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(String(localized: "自定义 CSS 变量"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.text(0.8))
                            Spacer()
                            Button {
                                theme.customVariables["--my-var"] = "1"
                            } label: {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.shared.accent)
                            }
                            .buttonStyle(.plain)
                            .help(String(localized: "添加一个变量"))
                        }

                        Text(String(localized: "以 -- 开头，注入到导出的 HTML 的 :root 里"))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.text(0.4))

                        ForEach(theme.customVariables.keys.sorted(), id: \.self) { key in
                            HStack(spacing: 6) {
                                TextField("--name", text: Binding(
                                    get: { key },
                                    set: { newKey in
                                        if let v = theme.customVariables[key] {
                                            theme.customVariables.removeValue(forKey: key)
                                            theme.customVariables[newKey] = v
                                        }
                                    }
                                ))
                                .textFieldStyle(.plain)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.text(0.85))
                                .frame(width: 110)

                                TextField("value", text: Binding(
                                    get: { theme.customVariables[key] ?? "" },
                                    set: { theme.customVariables[key] = $0 }
                                ))
                                .textFieldStyle(.plain)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.text(0.85))

                                Button {
                                    theme.customVariables.removeValue(forKey: key)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.text(0.35))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !theme.customVariables.isEmpty {
                            Text(theme.customCSS.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(Theme.text(0.4))
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "导出主题"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
            .fileImporter(isPresented: $importingPresets, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    do {
                        let n = try themeStore.importFile(url)
                        note = String(localized: "已导入 \(n) 个预设")
                    } catch {
                        note = error.localizedDescription
                    }
                case .failure(let err):
                    note = err.localizedDescription
                }
            }
            .alert(String(localized: "重命名预设"), isPresented: Binding(
                get: { editingPreset != nil },
                set: { if !$0 { editingPreset = nil } }
            )) {
                TextField(String(localized: "预设名称"), text: $presetNameDraft)
                Button(String(localized: "取消"), role: .cancel) { editingPreset = nil }
                Button(String(localized: "保存")) {
                    if let p = editingPreset {
                        themeStore.rename(p, to: presetNameDraft)
                    }
                    editingPreset = nil
                }
            }
            .overlay(alignment: .bottom) {
                if let note {
                    Text(note)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Theme.surface(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.surface(0.15), lineWidth: 1))
                        .padding(.bottom, 16)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 460)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}

extension Color {
    /// 从 hex 字符串创建颜色（支持 #RGB / #RRGGBB）
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 3, let value = UInt64(s, radix: 16) else { return nil }
        let r, g, b: Double
        if s.count == 3 {
            r = Double((value >> 8) & 0xF) / 15.0
            g = Double((value >> 4) & 0xF) / 15.0
            b = Double(value & 0xF) / 15.0
        } else {
            r = Double((value >> 16) & 0xFF) / 255.0
            g = Double((value >> 8) & 0xFF) / 255.0
            b = Double(value & 0xFF) / 255.0
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    /// 转成 #RRGGBB 字符串
    var hexString: String? {
        #if os(iOS)
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        #elseif os(macOS)
        let c = NSColor(self)
        guard let r = c.usingColorSpace(.sRGB)?.redComponent,
              let g = c.usingColorSpace(.sRGB)?.greenComponent,
              let b = c.usingColorSpace(.sRGB)?.blueComponent else { return nil }
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        #else
        return nil
        #endif
    }
}
