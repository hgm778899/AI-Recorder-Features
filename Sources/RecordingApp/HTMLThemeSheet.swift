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

    /// 可选主题色（跟随 App 的 17 色板）
    private let colorOptions = Theme.presets

    var body: some View {
        NavigationStack {
            Form {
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
