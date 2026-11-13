import SwiftUI

/// HTML 导出主题的缩略图预览。
///
/// 用纯 SwiftUI 画出导出文件的大致观感（配色、圆角、表格条纹），
/// 让用户在保存预设前就看到效果。
struct HTMLThemeThumbnail: View {
    let theme: SearchResultExporter.HTMLTheme
    var size: CGFloat = 76

    var body: some View {
        VStack(spacing: 0) {
            // 标题条
            HStack(spacing: 3) {
                Circle().fill(accent).frame(width: 4, height: 4)
                RoundedRectangle(cornerRadius: 1)
                    .fill(fg.opacity(0.55))
                    .frame(width: size * 0.34, height: 3)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .background(bg)

            // 表格条纹
            VStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { (i: Int) in
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(accent.opacity(i == 0 ? 0.85 : 0.30))
                            .frame(width: size * 0.18, height: 3)
                        RoundedRectangle(cornerRadius: 1)
                            .fill(fg.opacity(0.30))
                            .frame(maxWidth: .infinity)
                            .frame(height: 3)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)

            // 底部横条
            HStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(accent.opacity(0.5))
                    .frame(width: size * 0.28, height: 3)
                RoundedRectangle(cornerRadius: 1)
                    .fill(fg.opacity(0.18))
                    .frame(width: size * 0.16, height: 3)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
            .padding(.top, 2)
        }
        .frame(width: size, height: size * 0.72)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Theme.surface(0.18), lineWidth: 1)
        )
        .environment(\.colorScheme, theme.forceLight ? .light : (darkBG ? .dark : .light))
    }

    // MARK: - 配色

    private var accent: Color { Color(hex: theme.accent) ?? .blue }

    private var fg: Color {
        theme.foreground.isEmpty
            ? (darkBG ? .white : .black)
            : (Color(hex: theme.foreground) ?? .black)
    }

    private var bg: Color {
        theme.background.isEmpty
            ? (darkBG ? Color(red: 0.05, green: 0.05, blue: 0.07) : .white)
            : (Color(hex: theme.background) ?? .white)
    }

    /// 深色背景判定（自定义背景色时按亮度判断）
    private var darkBG: Bool {
        if !theme.background.isEmpty {
            if let c = Color(hex: theme.background) {
                // 用相对亮度粗判
                return c.approximateLuminance < 0.5
            }
            return false
        }
        // 未指定背景 → 默认浅色（除非强制深色预设）
        return theme.foreground.isEmpty == false &&
            (Color(hex: theme.foreground)?.approximateLuminance ?? 1) < 0.5
    }
}

extension Color {
    /// 近似计算相对亮度（用于判断深浅色）
    var approximateLuminance: Double {
        #if os(iOS)
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
        #elseif os(macOS)
        let ns = NSColor(self)
        guard let rgb = ns.usingColorSpace(.sRGB) else { return (0.5) }
        return 0.2126 * Double(rgb.redComponent)
             + 0.7152 * Double(rgb.greenComponent)
             + 0.0722 * Double(rgb.blueComponent)
        #else
        return 0.5
        #endif
    }
}
