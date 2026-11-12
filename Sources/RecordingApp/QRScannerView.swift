import Foundation
#if os(iOS)
import SwiftUI
import VisionKit
import AVFoundation

/// 二维码扫码器（VisionKit DataScannerViewController）。
///
/// 仅 iOS 16+ 且设备支持时可用；不支持时 UI 会隐藏扫码入口，
/// 用户仍可用「复制链接 / 粘贴链接」导入。
@available(iOS 16.0, *)
struct QRScannerView: UIViewControllerRepresentable {
    /// 扫码得到的内容
    var onScan: (String) -> Void
    /// 扫码失败 / 不支持
    var onFailure: (String?) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let parent: QRScannerView

        init(_ parent: QRScannerView) { self.parent = parent }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard let item = addedItems.first else { return }
            var payload: String? = nil
            switch item {
            case .barcode(let barcode):
                payload = barcode.payloadStringValue
            default:
                break
            }
            guard let text = payload, !text.isEmpty else { return }
            // 停扫，避免重复回调
            dataScanner.stopScanning()
            parent.onScan(text)
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            parent.onFailure(error.localizedDescription)
        }
    }
}

/// 扫码能力检测
@MainActor
enum QRScannerSupport {
    /// 当前设备是否支持扫码
    static var isAvailable: Bool {
        if #available(iOS 16.0, *) {
            return DataScannerViewController.isSupported && DataScannerViewController.isAvailable
        }
        return false
    }

    /// 不可用时的原因
    static var unavailableReason: String? {
        if #available(iOS 16.0, *) {
            if !DataScannerViewController.isSupported {
                return String(localized: "本机不支持二维码识别")
            }
            if !DataScannerViewController.isAvailable {
                return String(localized: "摄像头不可用或未授权")
            }
            return nil
        }
        return String(localized: "需要 iOS 16 或更高版本")
    }
}
#else
import Foundation
import SwiftUI

/// 非 iOS 平台不支持扫码（仅占位，保持调用点统一）
@MainActor
enum QRScannerSupport {
    static var isAvailable: Bool { false }
    static var unavailableReason: String? { String(localized: "当前平台不支持扫码，请用复制链接导入") }
}
#endif
