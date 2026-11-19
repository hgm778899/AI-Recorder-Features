import SwiftUI

/// 平台画布：iOS 保留极光底，macOS 使用安静的实色窗口底。
struct AppCanvasBackground: View {
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        #if os(macOS)
        Theme.pageBackground
        #else
        AuroraBackground()
        #endif
    }
}
