// Renders the DiskLens app icon (1024×1024 PNG) with CoreGraphics.
// Usage: swiftc scripts/make_icon.swift -o .build/make_icon && .build/make_icon Resources/icon-1024.png

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func rgba(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [
        CGFloat((hex >> 16) & 0xFF) / 255.0,
        CGFloat((hex >> 8) & 0xFF) / 255.0,
        CGFloat(hex & 0xFF) / 255.0,
        alpha
    ])!
}

let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Flip so the drawing coordinates match a top-left origin.
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

let S = CGFloat(size)

// MARK: Background squircle

let bgRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let bgPath = CGPath(roundedRect: bgRect, cornerWidth: 186, cornerHeight: 186, transform: nil)

// Soft drop shadow under the tile
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 16), blur: 34, color: rgba(0x000000, 0.55))
ctx.addPath(bgPath)
ctx.setFillColor(rgba(0x0B1320))
ctx.fillPath()
ctx.restoreGState()

// Tile gradient
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()
let bgGradient = CGGradient(colorsSpace: colorSpace, colors: [
    rgba(0x1C2D4A), rgba(0x101B30), rgba(0x070C16)
] as CFArray, locations: [0.0, 0.48, 1.0])!
ctx.drawLinearGradient(bgGradient, start: CGPoint(x: 220, y: 120), end: CGPoint(x: 820, y: 930), options: [])

// Aurora glows
func glow(center: CGPoint, radius: CGFloat, color: CGColor) {
    let gradient = CGGradient(colorsSpace: colorSpace, colors: [color, rgba(0x000000, 0.0)] as CFArray, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}
glow(center: CGPoint(x: 210, y: 850), radius: 480, color: rgba(0x34E3B4, 0.46))
glow(center: CGPoint(x: 860, y: 200), radius: 440, color: rgba(0x3F82FF, 0.50))
glow(center: CGPoint(x: 840, y: 900), radius: 420, color: rgba(0x8B5CF6, 0.34))

// Subtle dotted texture
ctx.setFillColor(rgba(0xFFFFFF, 0.045))
var dy: CGFloat = 130
while dy < 900 {
    var dx: CGFloat = 130
    while dx < 900 {
        ctx.fillEllipse(in: CGRect(x: dx, y: dy, width: 3.2, height: 3.2))
        dx += 30
    }
    dy += 30
}

// Vignette at the bottom for depth
let vignette = CGGradient(colorsSpace: colorSpace, colors: [rgba(0x000000, 0.0), rgba(0x02050B, 0.40)] as CFArray, locations: [0.55, 1.0])!
ctx.drawLinearGradient(vignette, start: CGPoint(x: 512, y: 600), end: CGPoint(x: 512, y: 940), options: [])
ctx.restoreGState()

// Inner rim highlight
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: bgRect.insetBy(dx: 3, dy: 3), cornerWidth: 183, cornerHeight: 183, transform: nil))
ctx.setStrokeColor(rgba(0xFFFFFF, 0.16))
ctx.setLineWidth(5)
ctx.strokePath()
ctx.restoreGState()

// MARK: Glyph — gradient magnifier with a glowing lens core

let center = CGPoint(x: 470, y: 470)
let ringRadius: CGFloat = 208
let ringWidth: CGFloat = 82

let ringStroke = CGPath(ellipseIn: CGRect(x: center.x - ringRadius, y: center.y - ringRadius,
                                          width: ringRadius * 2, height: ringRadius * 2),
                        transform: nil)
    .copy(strokingWithWidth: ringWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)

let handleStart = CGPoint(x: center.x + ringRadius * 0.7071, y: center.y + ringRadius * 0.7071)
let handleEnd = CGPoint(x: 752, y: 752)
let handleLine = CGMutablePath()
handleLine.move(to: handleStart)
handleLine.addLine(to: handleEnd)
let handleStroke = handleLine.copy(strokingWithWidth: 88, lineCap: .round, lineJoin: .round, miterLimit: 10)

// Drop shadow + dark underlay so the gradient reads crisply over the glows
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 22), blur: 44, color: rgba(0x000000, 0.55))
ctx.addPath(handleStroke)
ctx.setFillColor(rgba(0x1A3A66))
ctx.fillPath()
ctx.addPath(ringStroke)
ctx.setFillColor(rgba(0x1A3A66))
ctx.fillPath()
ctx.restoreGState()

// Gradient fill for both ring and handle
let glyphPath = CGMutablePath()
glyphPath.addPath(ringStroke)
glyphPath.addPath(handleStroke)
ctx.saveGState()
ctx.addPath(glyphPath)
ctx.clip()
let glyphGradient = CGGradient(colorsSpace: colorSpace, colors: [
    rgba(0xA8FFE8), rgba(0x6FF2CB), rgba(0x49A8FF), rgba(0x7C6BFF), rgba(0xA78BFA)
] as CFArray, locations: [0.0, 0.24, 0.52, 0.80, 1.0])!
ctx.drawLinearGradient(glyphGradient, start: CGPoint(x: 280, y: 270), end: CGPoint(x: 770, y: 770), options: [])
// Soft top-edge sheen
let sheen = CGGradient(colorsSpace: colorSpace, colors: [rgba(0xFFFFFF, 0.34), rgba(0xFFFFFF, 0.0)] as CFArray, locations: [0.0, 1.0])!
ctx.drawLinearGradient(sheen, start: CGPoint(x: 470, y: 240), end: CGPoint(x: 470, y: 520), options: [])
ctx.restoreGState()

// Glint arc on the upper-left of the ring
ctx.saveGState()
let glint = CGMutablePath()
glint.addArc(center: center, radius: ringRadius + 12, startAngle: -2.72, endAngle: -2.18, clockwise: false)
ctx.addPath(glint)
ctx.setStrokeColor(rgba(0xFFFFFF, 0.55))
ctx.setLineWidth(16)
ctx.setLineCap(.round)
ctx.strokePath()
ctx.restoreGState()

// Lens core: a glowing orb inside the ring
let coreCenter = center
ctx.saveGState()
let coreGlow = CGGradient(colorsSpace: colorSpace, colors: [rgba(0x7CF5D2, 0.55), rgba(0x4FA8FF, 0.18), rgba(0x4FA8FF, 0.0)] as CFArray, locations: [0.0, 0.55, 1.0])!
ctx.drawRadialGradient(coreGlow, startCenter: coreCenter, startRadius: 10, endCenter: coreCenter, endRadius: 132, options: [])

let coreRect = CGRect(x: coreCenter.x - 54, y: coreCenter.y - 54, width: 108, height: 108)
ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 20, color: rgba(0x04251D, 0.45))
ctx.addEllipse(in: coreRect)
ctx.clip()
let coreGradient = CGGradient(colorsSpace: colorSpace, colors: [rgba(0xFFFFFF), rgba(0x9BFFE6), rgba(0x4F9CFF)] as CFArray, locations: [0.0, 0.55, 1.0])!
ctx.drawLinearGradient(coreGradient, start: CGPoint(x: coreCenter.x - 54, y: coreCenter.y - 54),
                       end: CGPoint(x: coreCenter.x + 54, y: coreCenter.y + 54), options: [])
ctx.restoreGState()

// Highlight on the core
ctx.setFillColor(rgba(0xFFFFFF, 0.85))
ctx.fillEllipse(in: CGRect(x: coreCenter.x - 28, y: coreCenter.y - 30, width: 22, height: 22))

// MARK: Write PNG

let image = ctx.makeImage()!
let url = URL(fileURLWithPath: outputPath) as CFURL
let destination = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    fputs("Failed to write \(outputPath)\n", stderr)
    exit(1)
}
print("Wrote \(outputPath)")
