import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// 二维码生成（CoreImage）。
enum QRCodeGenerator {
    private static let context = CIContext()

    /// 生成二维码图片
    /// - Parameters:
    ///   - text: 编码内容
    ///   - size: 输出尺寸（像素）
    static func image(for text: String, size: CGFloat = 512) -> Image? {
        guard let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }

        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return Image(decorative: cgImage, scale: 1)
    }

    /// 生成带边距的二维码视图（白底 + 静区）
    static func view(for text: String, size: CGFloat = 200) -> some View {
        Group {
            if let img = image(for: text, size: size * 3) {
                img
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .fill(Theme.surface(0.08))
                    .overlay {
                        Image(systemName: "qrcode")
                            .font(.system(size: size * 0.4, weight: .light))
                            .foregroundStyle(Theme.text(0.3))
                    }
            }
        }
        .padding(12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// 直接用 CoreImage 渲染 PNG（两端通用，避免 UIKit/AppKit 差异）
    static func pngData(for text: String, size: CGFloat = 512) -> Data? {
        guard let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        #if os(macOS)
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
        #else
        let rep = UIImage(cgImage: cgImage)
        return rep.pngData()
        #endif
    }
}

/// 二维码图片导出（PNG，便于分享/保存）
enum QRCodeExporter {
    /// 导出 PNG 数据
    static func pngData(for text: String, size: CGFloat = 512) -> Data? {
        QRCodeGenerator.pngData(for: text, size: size)
    }
}
