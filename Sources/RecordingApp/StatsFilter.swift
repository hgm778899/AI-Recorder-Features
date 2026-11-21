import Foundation

/// 统计页的联动筛选条件：按主题或说话人过滤指标、趋势与时序图。
enum StatsFilter: Equatable {
    case tag(String)
    case speaker(String)

    var label: String {
        switch self {
        case .tag(let name): return String(format: String(localized: "主题 · %@"), name)
        case .speaker(let name): return String(format: String(localized: "说话人 · %@"), name)
        }
    }

    var icon: String {
        switch self {
        case .tag: return "tag"
        case .speaker: return "person.wave.2"
        }
    }
}
