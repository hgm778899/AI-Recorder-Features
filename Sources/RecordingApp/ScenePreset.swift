import Foundation
import SwiftUI

/// 场景预设：一键配置「录音时」的各项开关。
///
/// 内置三个（会议 / 学习 / 访谈），用户可以复制、改名、增删自己的预设。
/// 预设只存在本机（UserDefaults + JSON），可随录音库一起备份。
struct ScenePreset: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var icon: String
    /// 自动增益（稳音量）
    var enableAGC: Bool = false
    /// 固定时长自动分段（秒；0 = 不分段）
    var segmentEvery: TimeInterval = 0
    /// 按静音自动分段
    var segmentBySilence: Bool = false
    /// 实时字幕
    var liveCaptions: Bool = false
    /// 实时纪要
    var liveSummary: Bool = false
    /// 语音指令（说「开始/停止录音」）
    var voiceCommands: Bool = false
    /// 关键词自动打点
    var keywordWatching: Bool = false
    /// 该场景的关键词（逗号分隔保存）
    var keywords: [String] = []
    /// 该场景的专业词库（逗号分隔保存）
    var hotwords: [String] = []
    /// 内置预设不可删除
    var isBuiltIn: Bool = false

    /// 可选图标
    static let icons = ["person.3", "book", "mic", "graduationcap", "briefcase",
                        "waveform", "bubble.left.and.bubble.right", "lightbulb",
                        "heart", "bolt", "music.note", "doc.text"]

    static func splitWords(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "，,、;；\n "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

/// 场景预设存储
@MainActor
final class ScenePresetStore: ObservableObject {
    static let shared = ScenePresetStore()
    private static let key = "scenes.presets"

    @Published var presets: [ScenePreset] {
        didSet { save() }
    }

    init() {
        presets = Self.load()
    }

    /// 内置预设（每次启动都会补齐，用户改不动）
    static let builtIns: [ScenePreset] = [
        ScenePreset(id: "builtin.meeting", name: "会议", icon: "person.3",
                    enableAGC: true, segmentEvery: 0, segmentBySilence: false,
                    liveCaptions: true, liveSummary: true, voiceCommands: false,
                    keywordWatching: true,
                    keywords: ["重点", "决定", "风险", "待办", "结论"],
                    isBuiltIn: true),
        ScenePreset(id: "builtin.study", name: "学习", icon: "book",
                    enableAGC: false, segmentEvery: 0, segmentBySilence: true,
                    liveCaptions: true, liveSummary: false, voiceCommands: false,
                    keywordWatching: true,
                    keywords: ["重点", "考点", "例题"],
                    isBuiltIn: true),
        ScenePreset(id: "builtin.interview", name: "访谈", icon: "mic",
                    enableAGC: true, segmentEvery: 0, segmentBySilence: true,
                    liveCaptions: true, liveSummary: true, voiceCommands: false,
                    keywordWatching: false,
                    isBuiltIn: true)
    ]

    /// 新建一个预设（复制自某个已有预设）
    func duplicate(_ preset: ScenePreset) -> ScenePreset {
        var copy = preset
        copy.id = "custom." + UUID().uuidString
        copy.name = preset.name + " 副本"
        copy.isBuiltIn = false
        return copy
    }

    func add(_ preset: ScenePreset) {
        presets.append(preset)
    }

    func update(_ preset: ScenePreset) {
        guard let i = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        // 内置预设只允许改开关，不允许改名/换图标
        if presets[i].isBuiltIn {
            presets[i].enableAGC = preset.enableAGC
            presets[i].segmentEvery = preset.segmentEvery
            presets[i].segmentBySilence = preset.segmentBySilence
            presets[i].liveCaptions = preset.liveCaptions
            presets[i].liveSummary = preset.liveSummary
            presets[i].voiceCommands = preset.voiceCommands
            presets[i].keywordWatching = preset.keywordWatching
            presets[i].keywords = preset.keywords
            presets[i].hotwords = preset.hotwords
        } else {
            presets[i] = preset
        }
    }

    func remove(id: String) {
        presets.removeAll { $0.id == id && !$0.isBuiltIn }
    }

    func move(fromOffsets: IndexSet, toOffset: Int) {
        presets.move(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    private func save() {
        let custom = presets.filter { !$0.isBuiltIn }
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    private static func load() -> [ScenePreset] {
        var result = builtIns
        if let data = UserDefaults.standard.data(forKey: key),
           let custom = try? JSONDecoder().decode([ScenePreset].self, from: data) {
            result.append(contentsOf: custom)
        }
        return result
    }
}
