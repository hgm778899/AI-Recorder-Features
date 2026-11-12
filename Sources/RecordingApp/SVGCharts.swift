import Foundation

/// 内嵌 SVG 图表生成（用于 HTML 导出）。
///
/// 不依赖 JS 图表库：直接画 SVG，浏览器/邮件客户端/打印都能正常渲染。
enum SVGCharts {

    /// 柱状图（时间分布 / 来源排行）
    /// - Parameters:
    ///   - items: (标签, 数值) 列表
    ///   - width / height: 画布尺寸
    ///   - accent: 主色
    static func barChart(items: [(label: String, value: Int)],
                          width: Int = 720,
                          height: Int = 220,
                          accent: String = "#0a84ff") -> String {
        guard !items.isEmpty else { return "" }

        let padL = 34.0, padR = 12.0, padT = 12.0, padB = 28.0
        let plotW = Double(width) - padL - padR
        let plotH = Double(height) - padT - padB
        let maxV = max(1, items.map(\.value).max() ?? 1)
        let slot = plotW / Double(items.count)
        let barW = max(3.0, slot * 0.6)

        var out = """
        <svg class="chart" viewBox="0 0 \(width) \(height)" width="100%" height="\(height)" \
        xmlns="http://www.w3.org/2000/svg" role="img" aria-label="chart">
        <g class="grid">
        """

        // 横向网格线 + y 轴刻度
        let gridLines = 4
        for i in 0...gridLines {
            let y = padT + plotH * Double(i) / Double(gridLines)
            let v = Int(round(Double(maxV) * Double(gridLines - i) / Double(gridLines)))
            out += """
            <line x1="\(padL)" y1="\(fmt(y))" x2="\(fmt(Double(width) - padR))" y2="\(fmt(y))" \
            stroke="currentColor" stroke-opacity="0.12" stroke-width="1"/>
            <text x="\(padL - 6)" y="\(fmt(y + 4))" text-anchor="end" font-size="10" \
            fill="currentColor" fill-opacity="0.5">\(v)</text>
            """
        }

        out += "</g>\n<g class=\"bars\">\n"

        for (i, item) in items.enumerated() {
            let h = plotH * Double(item.value) / Double(maxV)
            let x = padL + slot * Double(i) + (slot - barW) / 2
            let y = padT + plotH - h
            out += """
            <rect x="\(fmt(x))" y="\(fmt(y))" width="\(fmt(barW))" height="\(fmt(max(1.0, h)))" \
            rx="3" fill="\(accent)" fill-opacity="0.85"><title>\(escapeXML(item.label)): \(item.value)</title></rect>
            """
        }

        out += "</g>\n<g class=\"axis\">\n"

        // x 轴标签（过密时抽样）
        let labelStep = max(1, items.count / 8)
        for (i, item) in items.enumerated() where i % labelStep == 0 {
            let x = padL + slot * Double(i) + slot / 2
            out += """
            <text x="\(fmt(x))" y="\(height - 10)" text-anchor="middle" font-size="10" \
            fill="currentColor" fill-opacity="0.55">\(escapeXML(item.label))</text>
            """
        }

        out += "</g></svg>"
        return out
    }

    /// 环形图（分组占比）
    static func donutChart(items: [(label: String, value: Int)],
                           width: Int = 720,
                           height: Int = 220,
                           accent: String = "#0a84ff",
                           colors: [String]? = nil) -> String {
        guard !items.isEmpty else { return "" }
        let total = max(1, items.reduce(0) { $0 + $1.value })
        // 调色盘：主色 + 若干衍生色（用主色的明度档近似）
        let palette = colors ?? [accent, "#7c5cff", "#30b0a0", "#f0803c", "#e8557f", "#8a94a6"]

        let cx = Double(height) / 2
        let cy = Double(height) / 2
        let r = Double(height) / 2 - 14
        let strokeWidth = 22.0

        var out = """
        <svg class="chart donut" viewBox="0 0 \(width) \(height)" width="100%" height="\(height)" \
        xmlns="http://www.w3.org/2000/svg" role="img" aria-label="donut">
        """

        var startAngle = -Double.pi / 2
        for (i, item) in items.enumerated() {
            let frac = Double(item.value) / Double(total)
            let endAngle = startAngle + frac * 2 * Double.pi
            let color = palette[i % palette.count]
            let largeArc = frac > 0.5 ? 1 : 0
            let x1 = cx + r * cos(startAngle), y1 = cy + r * sin(startAngle)
            let x2 = cx + r * cos(endAngle), y2 = cy + r * sin(endAngle)
            out += """
            <path d="M \(fmt(x1)) \(fmt(y1)) A \(fmt(r)) \(fmt(r)) 0 \(largeArc) 1 \(fmt(x2)) \(fmt(y2))" \
            fill="none" stroke="\(color)" stroke-width="\(fmt(strokeWidth))">
            <title>\(escapeXML(item.label)): \(item.value)</title></path>
            """
            startAngle = endAngle
        }

        // 中心文字
        out += """
        <text x="\(fmt(cx))" y="\(fmt(cy + 5))" text-anchor="middle" font-size="20" \
        font-weight="600" fill="currentColor">\(total)</text>
        <text x="\(fmt(cx))" y="\(fmt(cy + 20))" text-anchor="middle" font-size="10" \
        fill="currentColor" fill-opacity="0.5">合计</text>
        </svg>
        """
        return out
    }

    /// 迷你横向条（来源排行，放在表格行里用）
    static func miniBar(ratio: Double, width: Int = 60, height: Int = 8, accent: String = "#0a84ff") -> String {
        let w = max(1.0, min(1.0, ratio) * Double(width))
        return """
        <svg class="minibar" width="\(width)" height="\(height)" viewBox="0 0 \(width) \(height)" \
        xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
        <rect x="0" y="0" width="\(width)" height="\(height)" rx="\(height/2)" fill="currentColor" fill-opacity="0.12"/>
        <rect x="0" y="0" width="\(fmt(w))" height="\(height)" rx="\(height/2)" fill="\(accent)"/>
        </svg>
        """
    }

    // MARK: - 工具

    /// 数字格式化（去掉无意义的小数）
    private static func fmt(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        if r == r.rounded() { return String(Int(r)) }
        return String(format: "%.2f", r)
    }

    /// XML 转义
    static func escapeXML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
