import SwiftUI

// MARK: - iOS 专属小控件（macOS 上也可用，均为纯视觉/交互增强）

/// 呼吸图标（空状态、欢迎等）
struct PulsingIcon: View {
    let systemName: String
    var size: CGFloat = 52
    @State private var animate = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size))
            .foregroundStyle(Theme.text(0.16))
            .scaleEffect(animate ? 1.12 : 0.92)
            .opacity(animate ? 0.5 : 0.2)
            .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: animate)
            .onAppear { animate = true }
    }
}

/// 按压缩放样式
/// 按压反馈（un-slop：不做弹性缩放，只做轻微变暗）
struct ScalePressStyle: ButtonStyle {
    var scale: CGFloat = 1   // 保留参数以兼容调用点，不再使用
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 左滑露出操作按钮（置顶 / 删除）
struct SwipeRow<Content: View>: View {
    let pinTitle: String
    let pinColor: Color
    let onPin: () -> Void
    let onDelete: () -> Void
    private let content: Content

    @State private var offset: CGFloat = 0
    private let actionWidth: CGFloat = 76

    init(pinTitle: String, pinColor: Color,
         onPin: @escaping () -> Void, onDelete: @escaping () -> Void,
         @ViewBuilder content: () -> Content) {
        self.pinTitle = pinTitle
        self.pinColor = pinColor
        self.onPin = onPin
        self.onDelete = onDelete
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                Button(action: onPin) {
                    VStack(spacing: 3) {
                        Image(systemName: "pin.fill").font(.system(size: 16, weight: .semibold))
                        Text(LocalizedStringKey(pinTitle)).font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Theme.text())
                    .frame(width: actionWidth, height: 64)
                    .background(pinColor)
                }
                .buttonStyle(.plain)
                Button(action: onDelete) {
                    VStack(spacing: 3) {
                        Image(systemName: "trash.fill").font(.system(size: 16, weight: .semibold))
                        Text("删除").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Theme.text())
                    .frame(width: actionWidth, height: 64)
                    .background(Color.red.opacity(0.9))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            // 未滑动时完全隐藏操作按钮：
            // 卡片是半透明玻璃，按钮若始终存在会透过卡片显形（彩色涂抹）。
            // 用 offset 让按钮随内容一起滑出，仅在滑动时露出。
            .offset(x: offset + actionWidth * 2)

            content
                .offset(x: offset)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { v in
                            if v.translation.width < 0 {
                                offset = max(-actionWidth * 2, v.translation.width)
                            }
                        }
                        .onEnded { v in
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                offset = v.translation.width < -50 ? -actionWidth * 2 : 0
                            }
                        }
                )
        }
        .clipped()
    }
}
