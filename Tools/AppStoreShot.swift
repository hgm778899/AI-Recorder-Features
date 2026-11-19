#!/usr/bin/env swift
// App Store 截图合成工具：顶部营销文案 + 下方设备截图卡片（不改画布尺寸）。
//
// 用法：
//   swift Tools/AppStoreShot.swift <输入.png> <输出.png> "主标题" ["副标题"]
//
// 画布保持原始分辨率（App Store 要求与设备分辨率一致）。
// 文案独占顶部区域，App 截图等比缩成圆角卡片放在下方，避免盖住应用标题与内容。

import AppKit

let args = CommandLine.arguments
guard args.count >= 4 else {
    FileHandle.standardError.write("用法: AppStoreShot <输入.png> <输出.png> \"主标题\" [\"副标题\"]\n".data(using: .utf8)!)
    exit(1)
}

let inPath = args[1]
let outPath = args[2]
let title = args[3]
let subtitle = args.count > 4 ? args[4] : ""

guard let src = NSImage(contentsOfFile: inPath) else {
    FileHandle.standardError.write("读不到图片: \(inPath)\n".data(using: .utf8)!)
    exit(2)
}

let size = src.size
let scaleFactor: Double = {
    guard let tiff = src.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff), size.width > 0 else { return 1 }
    return Double(rep.pixelsWide) / size.width
}()
let pixelSize = NSSize(width: size.width * scaleFactor, height: size.height * scaleFactor)

let W = size.width
let H = size.height

let out = NSImage(size: size)
out.lockFocus()

// 1) 中性深底：不用渐变、不用光晕
NSColor(calibratedRed: 0.047, green: 0.047, blue: 0.055, alpha: 1).setFill()
NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()

// 2) 顶部文案（独占一块区域）
let margin = W * 0.075
let titleSize = max(30, W * 0.073)
let subSize = max(18, W * 0.036)
let titleHeight = titleSize * 1.2
let subHeight = subSize * 1.35
let topPadding = H * 0.045
let textGap = W * 0.018

let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: titleSize, weight: .semibold),
    .foregroundColor: NSColor.white,
    .kern: -0.2
]
let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: subSize, weight: .regular),
    .foregroundColor: NSColor.white.withAlphaComponent(0.62)
]

let titleStr = NSAttributedString(string: title, attributes: titleAttrs)
let subStr = NSAttributedString(string: subtitle, attributes: subAttrs)

let titleY = H - topPadding - titleHeight
titleStr.draw(in: NSRect(x: margin, y: titleY, width: W - margin * 2, height: titleHeight))

let subY = titleY - textGap - subHeight
if !subtitle.isEmpty {
    subStr.draw(in: NSRect(x: margin, y: subY, width: W - margin * 2, height: subHeight))
}

// 3) 设备截图卡片：等比缩放，圆角裁切 + 发丝描边
let copyBottom = (subtitle.isEmpty ? titleY : subY) - H * 0.028
let bottomMargin = H * 0.02
let availableHeight = copyBottom - bottomMargin
let displayScale = min(availableHeight / H, (W - margin * 2) / W)
let drawW = W * displayScale
let drawH = H * displayScale
let frame = NSRect(x: (W - drawW) / 2, y: bottomMargin, width: drawW, height: drawH)
let corner: CGFloat = max(10, drawW * 0.032)

NSGraphicsContext.saveGraphicsState()
NSBezierPath(roundedRect: frame, xRadius: corner, yRadius: corner).addClip()
src.draw(in: frame)
NSGraphicsContext.restoreGraphicsState()

let border = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5),
                          xRadius: corner, yRadius: corner)
NSColor.white.withAlphaComponent(0.14).setStroke()
border.lineWidth = 1
border.stroke()

out.unlockFocus()

// 4) 导出
guard let tiff = out.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("导出失败\n".data(using: .utf8)!)
    exit(3)
}
try png.write(to: URL(fileURLWithPath: outPath))
print("OK \(outPath) \(Int(pixelSize.width))x\(Int(pixelSize.height))")
