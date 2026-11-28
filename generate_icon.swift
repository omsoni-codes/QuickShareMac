import AppKit
import CoreGraphics

let size: CGFloat = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let sourcePath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""

// Standard macOS squircle bounds (transparent outer margin)
let rect = CGRect(x: 96, y: 96, width: 832, height: 832)
let squircle = NSBezierPath(roundedRect: rect, xRadius: 190, yRadius: 190)

// Soft macOS dock shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 32, color: NSColor.black.withAlphaComponent(0.28).cgColor)
NSColor.black.setFill()
squircle.fill()
ctx.restoreGState()

ctx.saveGState()
squircle.addClip()

if let srcImg = NSImage(contentsOfFile: sourcePath) {
    // Crop slightly inward to eliminate the white outer border from the square source image
    let cropRect = CGRect(x: -24, y: -24, width: size + 48, height: size + 48)
    srcImg.draw(in: cropRect, from: .zero, operation: .sourceOver, fraction: 1.0)
} else {
    NSColor.systemBlue.setFill()
    squircle.fill()
}

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()

let pngData = rep.representation(using: .png, properties: [:])!
try! pngData.write(to: URL(fileURLWithPath: "\(outDir)/icon_1024x1024.png"))
