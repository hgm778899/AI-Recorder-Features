import SwiftUI

/// 提词镜需要的最小字幕源协议（便于 UI 预览与测试）
protocol TeleprompterSource: AnyObject {
    var isActive: Bool { get }
    var finalText: String { get }
    var partialText: String { get }
}

/// 提词镜：录音时全屏大字实时字幕，适合会议记录 / 采访 / 学习。
/// 可调字号与滚动速度，支持点击暂停自动滚动。
struct TeleprompterView: View {
    let liveTranscriber: TeleprompterSource

    @AppStorage("teleprompter.fontScale") private var fontScale: Double = 1.0
    @AppStorage("teleprompter.autoScroll") private var autoScroll = true
    @State private var paused = false

    private let scales: [Double] = [0.75, 1.0, 1.4, 1.9, 2.5]

    var body: some View {
        ZStack {
            // 背景：主题色渐变，弱化干扰
            LinearGradient(
                colors: [Theme.shared.accent.opacity(0.12), Theme.shared.accent2.opacity(0.18)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // 顶栏
                HStack(spacing: 10) {
                    Image(systemName: "text.book.closed.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("提词镜")
                        .font(.system(size: 14, weight: .bold))
                    if liveTranscriber.isActive {
                        Circle().fill(Color.red).frame(width: 6, height: 6)
                    }
                    Spacer()

                    // 字号
                    Menu {
                        ForEach(scales, id: \.self) { s in
                            Button {
                                fontScale = s
                            } label: {
                                Label("\(Int(s * 100))%", systemImage: fontScale == s ? "checkmark" : "")
                            }
                        }
                    } label: {
                        Label("\(Int(fontScale * 100))%", systemImage: "textformat.size")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    // 自动滚动开关
                    Button {
                        autoScroll.toggle()
                    } label: {
                        Image(systemName: autoScroll ? "arrow.down.to.line.compact" : "pause.fill")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help(autoScroll ? "自动滚动到底" : "已暂停滚动")

                    // 关闭
                    Button {
                        NotificationCenter.default.post(name: .closeTeleprompter, object: nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "关闭提词镜"))
                }
                .foregroundStyle(Theme.text(0.8))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

                Divider().overlay(Theme.surface(0.08))

                // 字幕正文
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if liveTranscriber.finalText.isEmpty && liveTranscriber.partialText.isEmpty {
                                Text("等待语音输入…")
                                    .font(.system(size: 20 * fontScale, weight: .medium))
                                    .foregroundStyle(Theme.text(0.3))
                                    .id("empty")
                            } else {
                                Text(liveTranscriber.finalText)
                                    .font(.system(size: 22 * fontScale, weight: .semibold))
                                    .foregroundStyle(Theme.text(0.95))
                                    .lineSpacing(6 * fontScale)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id("final")
                                if !liveTranscriber.partialText.isEmpty {
                                    Text(liveTranscriber.partialText)
                                        .font(.system(size: 22 * fontScale, weight: .semibold))
                                        .foregroundStyle(Theme.text(0.42))
                                        .italic()
                                        .lineSpacing(6 * fontScale)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id("partial")
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 22)
                    }
                    .onChange(of: liveTranscriber.finalText) { _, _ in
                        guard autoScroll, !paused else { return }
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo("partial", anchor: .bottom)
                        }
                    }
                    .onChange(of: liveTranscriber.partialText) { _, _ in
                        guard autoScroll, !paused else { return }
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo("partial", anchor: .bottom)
                        }
                    }
                    .onTapGesture { paused.toggle() }
                }
            }
        }
    }
}

extension Notification.Name {
    static let closeTeleprompter = Notification.Name("closeTeleprompter")
}
