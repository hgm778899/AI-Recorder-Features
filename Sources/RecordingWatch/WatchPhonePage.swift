#if os(watchOS)
import SwiftUI

struct WatchPhonePage: View {
    @ObservedObject private var session = WatchSession.shared

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 4) {
                Text("手机")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WatchTheme.text(0.55))
                Spacer(minLength: 2)
                Circle()
                    .fill(session.reachable ? WatchTheme.accent : WatchTheme.text(0.2))
                    .frame(width: 5, height: 5)
            }
            .padding(.bottom, 2)

            Image(systemName: "iphone")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(WatchTheme.text(0.5))

            Text(session.reachable ? "已连接 iPhone" : "未连接")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(WatchTheme.text(0.8))

            if session.phoneRecording {
                Text(WatchFormat.duration(session.phoneDuration))
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(WatchTheme.text())
                Text("iPhone 正在录音")
                    .font(.system(size: 9))
                    .foregroundStyle(WatchTheme.text(0.42))
            } else {
                Text("在 iPhone 上录音")
                    .font(.system(size: 9))
                    .foregroundStyle(WatchTheme.text(0.42))
            }

            Button {
                session.send(session.phoneRecording ? "stop" : "start")
            } label: {
                Text(session.phoneRecording ? "停止手机录音" : "开始手机录音")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(session.reachable
                                     ? WatchTheme.accent
                                     : WatchTheme.text(0.3))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(WatchTheme.text(0.07)))
                    .overlay(Capsule().strokeBorder(WatchTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(!session.reachable)
            .padding(.top, 2)

            if let error = session.lastError {
                Text(error)
                    .font(.system(size: 8))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }

            Spacer(minLength: 0)

            Text("需要 iPhone 上的 App 保持连接")
                .font(.system(size: 8))
                .foregroundStyle(WatchTheme.text(0.3))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }
}
#endif
