import Foundation
import SwiftUI

/// 录音标记点：从裸时间戳升级为「时间 + 名称 + 分组」。
///
/// v3.0 之前 `markers` 是 `[Double]`（纯时间）。
/// 这里保留对旧数据的解码兼容：旧的 `[Double]` 会被自动映射成无名标记。
struct RecordingMarker: Codable, Equatable, Identifiable, Hashable {
    enum CodingKeys: String, CodingKey {
        case time, name, group, colorIndex
    }

    /// 标记时刻（秒）
    var time: Double
    /// 标记名称（用户可重命名，空串表示未命名）
    var name: String = ""
    /// 所属分组（用于颜色分组；空串表示未分组）
    var group: String = ""
    /// 自定义颜色索引（-1 表示跟随分组色）
    var colorIndex: Int = -1

    var id: String { "\(time)-\(name)-\(group)" }

    /// 显示名（未命名时回落到时间）
    var displayName: String {
        name.isEmpty ? String(format: "%.0fs", time) : name
    }

    /// 是否已归入某个分组
    var isGrouped: Bool { !group.isEmpty }

    // MARK: - 旧数据兼容

    /// 兼容 v3.0 的纯 `[Double]` 标记数组
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let d = try? container.decode(Double.self) {
            self.time = d
            self.name = ""
            self.group = ""
            self.colorIndex = -1
        } else {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            time = try c.decode(Double.self, forKey: .time)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
            colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? -1
        }
    }

    init(time: Double, name: String = "", group: String = "", colorIndex: Int = -1) {
        self.time = time
        self.name = name
        self.group = group
        self.colorIndex = colorIndex
    }

    /// 编码时始终写结构化格式
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(time, forKey: .time)
        try c.encode(name, forKey: .name)
        try c.encode(group, forKey: .group)
        try c.encode(colorIndex, forKey: .colorIndex)
    }
}

/// 标记分组：颜色 + 名称，用户可自建。
struct MarkerGroup: Codable, Equatable, Identifiable, Hashable {
    var id: String { name }
    /// 分组名
    var name: String
    /// 调色板索引（对应 `MarkerPalette`）
    var colorIndex: Int

    init(name: String, colorIndex: Int) {
        self.name = name
        self.colorIndex = colorIndex
    }

    /// 内置分组：重点 / 待办 / 疑问 / 其他
    static let defaults: [MarkerGroup] = [
        MarkerGroup(name: "重点", colorIndex: 0),
        MarkerGroup(name: "待办", colorIndex: 1),
        MarkerGroup(name: "疑问", colorIndex: 2),
        MarkerGroup(name: "其他", colorIndex: 3)
    ]
}

/// 标记分组调色板。
///
/// 遵循全局「单色化」约定：同一色相的明度档位用于区分类别，
/// 这里是标记分组的例外——需要相互可辨，因此用多色相但保持低饱和。
enum MarkerPalette {
    /// 调色板（名称 + 颜色索引）
    static let names = ["琥珀", "青蓝", "紫罗兰", "翠绿", "玫红", "石板"]

    /// 索引对应颜色
    static func rgb(at index: Int) -> (r: Double, g: Double, b: Double) {
        switch index {
        case 0:  return (0.94, 0.65, 0.24)   // 琥珀
        case 1:  return (0.24, 0.62, 0.86)   // 青蓝
        case 2:  return (0.62, 0.48, 0.90)   // 紫罗兰
        case 3:  return (0.30, 0.72, 0.52)   // 翠绿
        case 4:  return (0.90, 0.44, 0.60)   // 玫红
        default: return (0.48, 0.55, 0.66)   // 石板
        }
    }

    /// 分组颜色（SwiftUI 侧由 Theme/Color 扩展提供）
    static func colorIndex(for group: String, groups: [MarkerGroup]) -> Int {
        groups.first(where: { $0.name == group })?.colorIndex ?? -1
    }
}

// MARK: - SwiftUI 颜色桥接
extension MarkerPalette {
    /// 调色板颜色
    static func color(at index: Int) -> Color {
        let c = MarkerPalette.rgb(at: index)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    /// 未分组标记使用主题主色
    static var ungrouped: Color { Theme.shared.accent }
}
