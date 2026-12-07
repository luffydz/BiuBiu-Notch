import Foundation
import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

// 生成 1024x1024 的 app 图标：圆角蓝底 + 白色「Biu」字标。
let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(data: nil,
                          width: size,
                          height: size,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    FileHandle.standardError.write("context failed\n".data(using: .utf8)!)
    exit(1)
}

// 圆角矩形底
let inset: CGFloat = 72
let rect = CGRect(x: inset, y: inset,
                  width: CGFloat(size) - inset * 2,
                  height: CGFloat(size) - inset * 2)
let radius = rect.width * 0.235
let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

ctx.saveGState()
ctx.addPath(shape)
ctx.clip()

let colors = [
    CGColor(srgbRed: 0.36, green: 0.60, blue: 1.00, alpha: 1.0),
    CGColor(srgbRed: 0.12, green: 0.33, blue: 0.92, alpha: 1.0)
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) {
    ctx.drawLinearGradient(gradient,
                           start: CGPoint(x: 0, y: CGFloat(size)),
                           end: CGPoint(x: CGFloat(size), y: 0),
                           options: [])
}
ctx.restoreGState()

// MARK: 字标「Biu」

/// 系统字体的圆角粗体，比默认无衬线更像 App 图标字标
func wordmarkFont(_ pointSize: CGFloat) -> NSFont {
    let base = NSFont.systemFont(ofSize: pointSize, weight: .heavy)
    let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
    return NSFont(descriptor: descriptor, size: pointSize) ?? base
}

/// 目标宽度：留出跟圆角底匹配的边距
let maxTextWidth: CGFloat = rect.width * 0.86

var fontSize: CGFloat = 460
var line: CTLine
var bounds: CGRect

// 字号按实际排版宽度收敛，避免不同系统字体版本下溢出圆角
while true {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: wordmarkFont(fontSize),
        .foregroundColor: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
        .kern: -fontSize * 0.02
    ]
    let attributed = NSAttributedString(string: "Biu", attributes: attributes)
    line = CTLineCreateWithAttributedString(attributed)
    bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    if bounds.width <= maxTextWidth || fontSize <= 120 { break }
    fontSize -= 8
}

// 字标垂直略高于绝对居中：视觉重心更稳
let textX = (CGFloat(size) - bounds.width) / 2 - bounds.origin.x
let textY = (CGFloat(size) - bounds.height) / 2 - bounds.origin.y + CGFloat(size) * 0.012
ctx.textMatrix = .identity
ctx.textPosition = CGPoint(x: textX, y: textY)
CTLineDraw(line, ctx)

guard let image = ctx.makeImage() else {
    FileHandle.standardError.write("image failed\n".data(using: .utf8)!)
    exit(1)
}

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let url = URL(fileURLWithPath: output)
guard let destination = CGImageDestinationCreateWithURL(url as CFURL,
                                                        UTType.png.identifier as CFString,
                                                        1, nil) else {
    FileHandle.standardError.write("destination failed\n".data(using: .utf8)!)
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)
CGImageDestinationFinalize(destination)
print("wrote \(output)")
