import SwiftUI

/// 首次启动引导：核心能力 + 隐私承诺。仅首启显示一次。
struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = Theme.shared
    @State private var page = 0
    @AppStorage("app.didOnboard") private var didOnboard = false

    private let pages: [(icon: String, title: String, body: String)] = [
        ("mic.fill", "录音与转写",
         "一键录音，支持实时字幕与录后自动转写。Apple 本地引擎可离线使用；切换讯飞方言引擎还能识别黄山话等地方方言。"),
        ("sparkles", "AI 纪要",
         "自动生成会议纪要、问答、长文与标签，支持说话人分离与声纹命名，录音秒变结构化笔记。"),
        ("lock.shield.fill", "本地优先 · 隐私安全",
         "录音默认只保存在本机。云同步与云端 AI 需你主动配置才会启用，密钥仅存本机钥匙串。")
    ]

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 12)
            Image(systemName: pages[page].icon)
                .font(.system(size: 56))
                .foregroundStyle(theme.gradient)
                .symbolEffect(.bounce, value: page)
                .accessibilityHidden(true)
            Text(pages[page].title)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
            Text(pages[page].body)
                .font(.scaled(14))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.horizontal, 32)
            Spacer(minLength: 12)

            HStack(spacing: 6) {
                ForEach(0..<pages.count, id: \.self) { i in
                    Circle()
                        .fill(i == page ? Color.white : Color.white.opacity(0.25))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityLabel("第\(page + 1)页，共\(pages.count)页")

            Button {
                if page < pages.count - 1 {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { page += 1 }
                } else {
                    didOnboard = true
                    dismiss()
                }
            } label: {
                Text(page < pages.count - 1 ? "下一步" : "开始使用")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(theme.gradient, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 32)

            if page < pages.count - 1 {
                Button {
                    didOnboard = true
                    dismiss()
                } label: {
                    Text("跳过")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.4))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 24)
        #if os(macOS)
        .frame(width: 380, height: 480)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
        .background(Color(red: 0.05, green: 0.05, blue: 0.12))
    }
}