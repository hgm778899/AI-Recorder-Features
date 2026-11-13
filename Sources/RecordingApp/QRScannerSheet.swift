import SwiftUI
#if os(iOS)
import VisionKit
#endif

/// 全屏扫码界面：扫码导入模板分享链接。
struct QRScannerSheet: View {
    var onScan: (String) -> Void
    var onCancel: () -> Void

    @State private var cameraDenied = false
    @State private var errorText: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            #if os(iOS)
            if #available(iOS 16.0, *), QRScannerSupport.isAvailable {
                QRScannerView { text in
                    onScan(text)
                } onFailure: { msg in
                    errorText = msg
                }
                .ignoresSafeArea()
            } else {
                fallbackView
            }
            #else
            fallbackView
            #endif

            VStack {
                HStack {
                    Button { onCancel() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "关闭"))

                    Spacer()
                }
                .padding(20)

                Spacer()

                // 取景框提示
                VStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: Theme.cardRadius)
                        .strokeBorder(.white.opacity(0.85), lineWidth: 3)
                        .frame(width: 220, height: 220)
                    Text(String(localized: "把二维码放进取景框"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                }

                Spacer()

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(.bottom, 24)
                }
            }
        }
        .onAppear { requestCameraIfNeeded() }
    }

    private var fallbackView: some View {
        VStack(spacing: 14) {
            Image(systemName: cameraDenied ? "lock.shield" : "qrcode.viewfinder")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.white.opacity(0.8))
            Text(cameraDenied ? String(localized: "需要相机权限才能扫码") : (QRScannerSupport.unavailableReason ?? String(localized: "当前无法扫码")))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button(String(localized: "用链接导入")) { onCancel() }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(.white.opacity(0.2), in: Capsule())
                .buttonStyle(.plain)
        }
    }

    private func requestCameraIfNeeded() {
        #if os(iOS)
        if let reason = QRScannerSupport.unavailableReason {
            cameraDenied = true
            errorText = reason
        }
        #endif
    }
}
