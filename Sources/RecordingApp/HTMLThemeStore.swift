import Foundation
import SwiftUI

/// HTML 导出主题预设：保存常用配色组合，下次一键复用。
///
/// 比如「会议纪要（蓝）」「复盘（橙）」「打印版（黑白）」，
/// 存了之后换台设备导入 JSON 也能复用。
@MainActor
final class HTMLThemeStore: ObservableObject {
    static let shared = HTMLThemeStore()

    /// 一个已保存的预设
    struct Preset: Codable, Equatable, Identifiable {
        var id: UUID = UUID()
        /// 预设名
        var name: String
        /// 主题参数
        var theme: SearchResultExporter.HTMLTheme

        init(name: String, theme: SearchResultExporter.HTMLTheme) {
            self.id = UUID()
            self.name = name
            self.theme = theme
        }
    }

    /// 已保存的预设
    @Published private(set) var presets: [Preset] = []

    private static let key = "htmlTheme.presets"

    private init() {
        let stored: [Preset]
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([Preset].self, from: data) {
            stored = decoded
        } else {
            stored = []
        }
        // 内置预设 + 用户保存的预设（同名以用户的为准）
        var names = Set(stored.map(\.name))
        var merged = stored
        for p in Self.builtIn where !names.contains(p.name) {
            merged.append(p)
            names.insert(p.name)
        }
        presets = merged
        save()
    }

    /// 内置行业预设
    static let builtIn: [Preset] = [
        Preset(name: String(localized: "默认（跟随系统）"),
               theme: SearchResultExporter.HTMLTheme()),
        Preset(name: String(localized: "会议纪要（蓝）"),
               theme: SearchResultExporter.HTMLTheme(accent: "#0A84FF")),
        Preset(name: String(localized: "访谈记录（紫）"),
               theme: SearchResultExporter.HTMLTheme(accent: "#7C5CFF")),
        Preset(name: String(localized: "复盘总结（橙）"),
               theme: SearchResultExporter.HTMLTheme(accent: "#F0803C")),
        Preset(name: String(localized: "客户跟进（青）"),
               theme: SearchResultExporter.HTMLTheme(accent: "#30B0A0")),
        Preset(name: String(localized: "教学讲义（绿）"),
               theme: SearchResultExporter.HTMLTheme(accent: "#30D158")),
        Preset(name: String(localized: "打印版（黑白）"),
               theme: SearchResultExporter.HTMLTheme(accent: "#333333",
                                                    background: "#FFFFFF",
                                                    foreground: "#000000",
                                                    forceLight: true)),
        Preset(name: String(localized: "深色汇报"),
               theme: SearchResultExporter.HTMLTheme(accent: "#5AC8FA",
                                                    background: "#0D0D12",
                                                    foreground: "#F2F2F7",
                                                    forceLight: true))
    ]

    private func save() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// 保存当前主题为预设
    @discardableResult
    func save(name: String, theme: SearchResultExporter.HTMLTheme) -> Preset {
        let preset = Preset(name: name, theme: theme)
        presets.append(preset)
        save()
        return preset
    }

    /// 删除预设
    func remove(_ preset: Preset) {
        presets.removeAll { $0.id == preset.id }
        save()
    }

    /// 重命名
    func rename(_ preset: Preset, to name: String) {
        guard let i = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[i].name = name
        save()
    }

    /// 导出预设（JSON，可分享）
    func exportData() -> Data? {
        try? JSONEncoder().encode(presets)
    }

    /// 导入预设
    @discardableResult
    func importData(_ data: Data) throws -> Int {
        let imported = try JSONDecoder().decode([Preset].self, from: data)
        guard !imported.isEmpty else {
            throw HTMLThemeStoreError.empty
        }
        let existing = Set(presets.map(\.name))
        var added = 0
        for p in imported where !existing.contains(p.name) {
            presets.append(p)
            added += 1
        }
        save()
        return added
    }

    /// 从文件导入
    @discardableResult
    func importFile(_ url: URL) throws -> Int {
        let needsStop = url.startAccessingSecurityScopedResource()
        defer { if needsStop { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try importData(data)
    }

    /// 导出到临时文件
    func writeExportFile() throws -> URL {
        guard let data = exportData() else {
            throw HTMLThemeStoreError.encodeFailed
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("HTML导出主题.json")
        try data.write(to: url, options: .atomic)
        return url
    }
}

enum HTMLThemeStoreError: LocalizedError {
    case empty
    case encodeFailed

    var errorDescription: String? {
        switch self {
        case .empty: return String(localized: "文件里没有主题预设")
        case .encodeFailed: return String(localized: "导出失败")
        }
    }
}
