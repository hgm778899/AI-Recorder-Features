import Foundation
import ActivityKit

/// 灵动岛 / 锁屏 Live Activity 属性。
/// 放在共享 framework，主 App 与 Widget 扩展同链接，ActivityKit 才能匹配活动与 UI。
public struct RecordingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var duration: Double
        public var isPaused: Bool
        public init(duration: Double, isPaused: Bool) {
            self.duration = duration
            self.isPaused = isPaused
        }
    }
    public var title: String
    public init(title: String) { self.title = title }
}
