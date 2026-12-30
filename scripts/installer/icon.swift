// Source of the Taskmanager app icon. Usage: swift icon.swift <output-1024.png>
// Run make-app-icon.sh to regenerate every size in Sources/Assets.xcassets/AppIcon.appiconset.
// All artwork is drawn by hand: SF Symbols must not be used in app icons.
import AppKit

// Renders the icon at 1024x1024 following the macOS icon grid (824 pt rounded-rect body
// centered in a 1024 canvas, with a soft drop shadow). Motif: a speed gauge whose glowing arc
// uses the app's download blue.
let canvas = 1024
let size = CGFloat(canvas)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func makeContext() -> CGContext {
    let c = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setShouldAntialias(true)
    c.interpolationQuality = .high
    return c
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func radians(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }

func point(_ center: CGPoint, _ radius: CGFloat, _ degrees: CGFloat) -> CGPoint {
    CGPoint(x: center.x + radius * cos(radians(degrees)), y: center.y + radius * sin(radians(degrees)))
}

// Palette, matching the DownloadSeries asset color.
let downloadBlue = rgb(0.04, 0.52, 1.00)
let downloadCyan = rgb(0.35, 0.84, 1.00)

// MARK: - Layout

let gaugeCenter = CGPoint(x: 512, y: 478)    // below canvas center: the open bottom makes it optically centered
let gaugeRadius: CGFloat = 268        // centerline of the ring
let ringWidth: CGFloat = 58
let startAngle: CGFloat = 225         // lower left; the gauge sweeps clockwise through the top
let sweep: CGFloat = 270
let value: CGFloat = 0.74             // fraction of the sweep that is lit
let valueAngle = startAngle - sweep * value

// MARK: - Background

let ctx = makeContext()
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: rgb(0, 0, 0, 0.35))
ctx.addPath(bodyPath)
ctx.setFillColor(rgb(0.05, 0.08, 0.17))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
// Midnight gradient: slate blue at the top to near-black navy at the bottom.
let bodyGradient = CGGradient(colorsSpace: space,
                              colors: [rgb(0.16, 0.24, 0.42), rgb(0.08, 0.13, 0.27), rgb(0.03, 0.05, 0.13)] as CFArray,
                              locations: [0, 0.5, 1])!
ctx.drawLinearGradient(bodyGradient, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
// Blue bloom behind the gauge for depth.
let bloom = CGGradient(colorsSpace: space, colors: [rgb(0.10, 0.45, 1.0, 0.30), rgb(0.10, 0.45, 1.0, 0)] as CFArray,
                       locations: [0, 1])!
ctx.drawRadialGradient(bloom, startCenter: gaugeCenter, startRadius: 0, endCenter: gaugeCenter, endRadius: 420, options: [])
ctx.restoreGState()

// Thin inner rim highlight along the top edge.
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
ctx.addPath(bodyPath)
ctx.setLineWidth(6)
ctx.replacePathWithStrokedPath()
ctx.clip()
let rim = CGGradient(colorsSpace: space, colors: [rgb(1, 1, 1, 0.35), rgb(1, 1, 1, 0)] as CFArray, locations: [0, 0.5])!
ctx.drawLinearGradient(rim, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
ctx.restoreGState()

// MARK: - Gauge

func arcPath(from: CGFloat, to: CGFloat, radius: CGFloat = gaugeRadius) -> CGPath {
    let p = CGMutablePath()
    p.addArc(center: gaugeCenter, radius: radius, startAngle: radians(from), endAngle: radians(to), clockwise: true)
    return p
}

// Unlit track.
ctx.saveGState()
ctx.addPath(arcPath(from: startAngle, to: startAngle - sweep))
ctx.setLineWidth(ringWidth)
ctx.setLineCap(.round)
ctx.setStrokeColor(rgb(1, 1, 1, 0.10))
ctx.strokePath()
ctx.restoreGState()

// Lit arc: a conic-style gradient approximated by a diagonal linear gradient clipped to the
// stroked arc, drawn twice (once as a soft glow, once crisp).
let litArc = arcPath(from: startAngle, to: valueAngle)
let arcGradient = CGGradient(colorsSpace: space, colors: [downloadBlue, downloadCyan] as CFArray, locations: [0, 1])!

func drawLitArc(in c: CGContext) {
    c.saveGState()
    c.addPath(litArc)
    c.setLineWidth(ringWidth)
    c.setLineCap(.round)
    c.replacePathWithStrokedPath()
    c.clip()
    c.drawLinearGradient(arcGradient, start: point(gaugeCenter, gaugeRadius + 40, 225),
                         end: point(gaugeCenter, gaugeRadius + 40, 20), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()
}

let arcLayer = makeContext()
drawLitArc(in: arcLayer)
let arcImage = arcLayer.makeImage()!
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 46, color: rgb(0.20, 0.65, 1.0, 0.85))
ctx.draw(arcImage, in: CGRect(x: 0, y: 0, width: size, height: size))
ctx.restoreGState()
ctx.draw(arcImage, in: CGRect(x: 0, y: 0, width: size, height: size))

// Tick marks inside the ring: major ticks every 45°, minor ticks in between.
let tickOuter = gaugeRadius - ringWidth / 2 - 26
for i in 0...12 {
    let angle = startAngle - sweep * CGFloat(i) / 12
    let major = i % 2 == 0
    let inner = tickOuter - (major ? 40 : 22)
    ctx.move(to: point(gaugeCenter, inner, angle))
    ctx.addLine(to: point(gaugeCenter, tickOuter, angle))
    ctx.setLineWidth(major ? 14 : 9)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(rgb(1, 1, 1, major ? 0.55 : 0.28))
    ctx.strokePath()
}

// MARK: - Needle

let needleLength: CGFloat = 214
let needleBase: CGFloat = 26
let needle = CGMutablePath()
needle.move(to: point(gaugeCenter, needleLength, valueAngle))
needle.addLine(to: point(gaugeCenter, needleBase, valueAngle + 90))
needle.addLine(to: point(gaugeCenter, 40, valueAngle + 180))
needle.addLine(to: point(gaugeCenter, needleBase, valueAngle - 90))
needle.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: rgb(0, 0.02, 0.12, 0.6))
ctx.addPath(needle)
ctx.setFillColor(rgb(1, 1, 1))
ctx.setLineJoin(.round)
ctx.setLineWidth(10)
ctx.setStrokeColor(rgb(1, 1, 1))
ctx.drawPath(using: .fillStroke)
// Hub.
ctx.addEllipse(in: CGRect(x: gaugeCenter.x - 46, y: gaugeCenter.y - 46, width: 92, height: 92))
ctx.setFillColor(rgb(1, 1, 1))
ctx.fillPath()
ctx.restoreGState()
ctx.addEllipse(in: CGRect(x: gaugeCenter.x - 20, y: gaugeCenter.y - 20, width: 40, height: 40))
ctx.setFillColor(rgb(0.08, 0.13, 0.27))
ctx.fillPath()

// MARK: - Output

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
