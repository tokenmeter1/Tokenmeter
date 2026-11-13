// Draws the Tokenmeter app icon: a throughput gauge with the needle running high, the value arc shading from
// blue through teal to amber. Usage: swift make-icon.swift OUT.png [size]
// icon/AppIcon.svg is the same drawing as an SVG; keep the two in step.
import AppKit
import CoreGraphics

let arguments = CommandLine.arguments
let output = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : "AppIcon-1024.png")
let size = arguments.count > 2 ? Int(arguments[2]) ?? 1024 : 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .high
// Draw on a 1024 grid with y growing downward, the same coordinates as AppIcon.svg.
ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
ctx.translateBy(x: 0, y: 1024)
ctx.scaleBy(x: 1, y: -1)

// macOS icon grid: an 824-point superellipse tile on a 1024 canvas, close to Apple's continuous corners.
let tile = CGMutablePath()
for i in 0..<180 {
    let t = 2 * CGFloat.pi * CGFloat(i) / 180, n: CGFloat = 5
    let c = cos(t), s = sin(t)
    let p = CGPoint(x: 512 + 412 * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n), y: 512 + 412 * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n))
    if i == 0 { tile.move(to: p) } else { tile.addLine(to: p) }
}
tile.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12 * CGFloat(size) / 1024), blur: 28 * CGFloat(size) / 1024, color: rgb(0x000000, 0.35))
ctx.addPath(tile); ctx.setFillColor(rgb(0x121419)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tile); ctx.clip()
let body = CGGradient(colorsSpace: space, colors: [rgb(0x363A45), rgb(0x121419)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(body, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])

// The gauge: a 270° dial open at the bottom, the value arc filled to 72%.
let center = CGPoint(x: 512, y: 560), radius: CGFloat = 268
func rad(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }
func point(_ r: CGFloat, _ degrees: CGFloat) -> CGPoint {
    CGPoint(x: center.x + r * cos(rad(degrees)), y: center.y + r * sin(rad(degrees)))
}
let start: CGFloat = 135, end: CGFloat = 405, value = start + (end - start) * 0.72

ctx.setLineCap(.round)
ctx.setLineWidth(64)
ctx.setStrokeColor(rgb(0xFFFFFF, 0.1))
ctx.addArc(center: center, radius: radius, startAngle: rad(start), endAngle: rad(end), clockwise: false)
ctx.strokePath()

ctx.saveGState()
ctx.addArc(center: center, radius: radius, startAngle: rad(start), endAngle: rad(value), clockwise: false)
ctx.replacePathWithStrokedPath()
ctx.clip()
let arcBox = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
let valueGradient = CGGradient(colorsSpace: space, colors: [rgb(0x3E8BD6), rgb(0x4FD1C5), rgb(0xF6B544)] as CFArray,
                               locations: [0, 0.55, 1])!
ctx.drawLinearGradient(valueGradient, start: CGPoint(x: arcBox.minX, y: arcBox.maxY),
                       end: CGPoint(x: arcBox.maxX, y: arcBox.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.restoreGState()

// Scale ticks outside the dial; every fifth is longer and brighter.
for i in 0...10 {
    let major = i % 5 == 0, angle = start + (end - start) * CGFloat(i) / 10
    ctx.setStrokeColor(rgb(0xFFFFFF, major ? 0.55 : 0.3))
    ctx.setLineWidth(major ? 14 : 9)
    ctx.move(to: point(radius + 58, angle))
    ctx.addLine(to: point(radius + (major ? 80 : 72), angle))
    ctx.strokePath()
}

// The needle and its hub.
ctx.setStrokeColor(rgb(0xF5F5F7)); ctx.setLineWidth(30)
ctx.move(to: center); ctx.addLine(to: point(radius - 40, value)); ctx.strokePath()
ctx.setFillColor(rgb(0xF5F5F7))
ctx.fillEllipse(in: CGRect(x: center.x - 52, y: center.y - 52, width: 104, height: 104))
ctx.setFillColor(rgb(0x1A1D24))
ctx.fillEllipse(in: CGRect(x: center.x - 20, y: center.y - 20, width: 40, height: 40))

// A soft sheen across the top of the tile.
let sheen = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.14), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 471), options: [])
ctx.restoreGState()

ctx.addPath(tile); ctx.setStrokeColor(rgb(0xFFFFFF, 0.08)); ctx.setLineWidth(3); ctx.strokePath()

let image = ctx.makeImage()!
try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: output)
print("Wrote \(output.path) (\(size)px)")
