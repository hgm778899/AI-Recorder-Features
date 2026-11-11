import SwiftUI

/// 关键词命中提示条：录音时命中自动打点关键词，弹出一行提示
struct KeywordHitBanner: View {
    let keyword: String
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.accent)
            Text(String(localized: "命中关键词"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.text(0.6))
            Text(keyword)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(theme.accent.opacity(0.14), in: Capsule())
            Spacer()
            Text(String(localized: "已自动打点"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.4))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glass(radius: 14)
    }
}
