// Renders the Claude Notch app icon at all required sizes into AppIcon.iconset.
// Run: swift scripts/make-icon.swift && iconutil -c icns AppIcon.iconset -o AppIcon.icns
import AppKit

func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

struct RGB { let r, g, b: CGFloat }
func mix(_ a: RGB, _ b: RGB, _ t: CGFloat) -> CGColor {
    CGColor(red: lerp(a.r, b.r, t), green: lerp(a.g, b.g, t), blue: lerp(a.b, b.b, t), alpha: 1)
}

let green = RGB(r: 0.25, g: 0.85, b: 0.56)
let amber = RGB(r: 0.98, g: 0.75, b: 0.24)
let coral = RGB(r: 0.90, g: 0.44, b: 0.31)

func gaugeColor(_ t: CGFloat) -> CGColor {
    t < 0.5 ? mix(green, amber, t * 2) : mix(amber, coral, (t - 0.5) * 2)
}

func drawIcon(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    let s = size / 1024.0

    // Big Sur-style rounded square with standard margins
    let card = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let cardPath = CGPath(roundedRect: card, cornerWidth: 185 * s, cornerHeight: 185 * s, transform: nil)
    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()

    // Near-black vertical gradient
    let space = CGColorSpaceCreateDeviceRGB()
    let bg = CGGradient(colorsSpace: space, colors: [
        CGColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1),
        CGColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    cg.drawLinearGradient(bg,
        start: CGPoint(x: card.midX, y: card.maxY),
        end: CGPoint(x: card.midX, y: card.minY), options: [])

    // Faint coral glow behind the center
    let glow = CGGradient(colorsSpace: space, colors: [
        CGColor(red: 0.90, green: 0.44, blue: 0.31, alpha: 0.30),
        CGColor(red: 0.90, green: 0.44, blue: 0.31, alpha: 0.0),
    ] as CFArray, locations: [0, 1])!
    let center = CGPoint(x: 512 * s, y: 468 * s)
    cg.drawRadialGradient(glow, startCenter: center, startRadius: 0,
        endCenter: center, endRadius: 430 * s, options: [])

    // Gauge: 270° track opening at the bottom, 72% filled
    let radius = 252 * s
    let lineWidth = 74 * s
    let startAngle = 1.25 * CGFloat.pi     // 225°
    let sweep = 1.5 * CGFloat.pi           // 270°, clockwise
    let fill: CGFloat = 0.72

    cg.setLineCap(.round)
    cg.setLineWidth(lineWidth)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
    cg.addArc(center: center, radius: radius,
              startAngle: startAngle, endAngle: startAngle - sweep, clockwise: true)
    cg.strokePath()

    // Filled portion drawn as many short segments with interpolated color
    let steps = 96
    for i in 0..<steps {
        let t0 = CGFloat(i) / CGFloat(steps) * fill
        let t1 = (CGFloat(i) + 1.15) / CGFloat(steps) * fill // slight overlap
        cg.setStrokeColor(gaugeColor(t0 / fill * 0.9))
        cg.setLineCap(i == 0 ? .round : .butt)
        cg.addArc(center: center, radius: radius,
                  startAngle: startAngle - t0 * sweep,
                  endAngle: startAngle - min(t1, fill) * sweep, clockwise: true)
        cg.strokePath()
    }

    // Bright tip dot at the end of the fill
    let tipAngle = startAngle - fill * sweep
    let tip = CGPoint(x: center.x + radius * cos(tipAngle), y: center.y + radius * sin(tipAngle))
    cg.setLineCap(.round)
    cg.setFillColor(gaugeColor(0.9))
    cg.fillEllipse(in: CGRect(x: tip.x - lineWidth / 2, y: tip.y - lineWidth / 2,
                              width: lineWidth, height: lineWidth))
    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
    let dotR = 16 * s
    cg.fillEllipse(in: CGRect(x: tip.x - dotR, y: tip.y - dotR, width: dotR * 2, height: dotR * 2))

    // Claude-style starburst: 6 rounded spokes through the center
    cg.setStrokeColor(CGColor(red: 0.87, green: 0.48, blue: 0.34, alpha: 1))
    cg.setLineWidth(44 * s)
    cg.setLineCap(.round)
    let spokeLen = 118 * s
    for i in 0..<6 {
        let a = CGFloat(i) * .pi / 6 * 2 + .pi / 12
        cg.move(to: CGPoint(x: center.x - spokeLen * cos(a), y: center.y - spokeLen * sin(a)))
        cg.addLine(to: CGPoint(x: center.x + spokeLen * cos(a), y: center.y + spokeLen * sin(a)))
        cg.strokePath()
    }

    // The notch itself, hanging from the top edge of the card
    let notchW = 316 * s, notchH = 74 * s, notchR = 26 * s
    let nx = card.midX - notchW / 2
    let ny = card.maxY - notchH
    let notch = CGMutablePath()
    notch.move(to: CGPoint(x: nx, y: card.maxY))
    notch.addLine(to: CGPoint(x: nx, y: ny + notchR))
    notch.addQuadCurve(to: CGPoint(x: nx + notchR, y: ny), control: CGPoint(x: nx, y: ny))
    notch.addLine(to: CGPoint(x: nx + notchW - notchR, y: ny))
    notch.addQuadCurve(to: CGPoint(x: nx + notchW, y: ny + notchR),
                       control: CGPoint(x: nx + notchW, y: ny))
    notch.addLine(to: CGPoint(x: nx + notchW, y: card.maxY))
    notch.closeSubpath()
    cg.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    cg.addPath(notch)
    cg.fillPath()
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    cg.setLineWidth(3 * s)
    cg.addPath(notch)
    cg.strokePath()

    // Tiny usage strip inside the notch
    let stripW = 210 * s, stripH = 12 * s
    let strip = CGRect(x: card.midX - stripW / 2, y: ny + 16 * s, width: stripW, height: stripH)
    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
    cg.addPath(CGPath(roundedRect: strip, cornerWidth: stripH / 2, cornerHeight: stripH / 2, transform: nil))
    cg.fillPath()
    var fillStrip = strip; fillStrip.size.width = stripW * 0.62
    cg.setFillColor(mix(green, green, 0))
    cg.addPath(CGPath(roundedRect: fillStrip, cornerWidth: stripH / 2, cornerHeight: stripH / 2, transform: nil))
    cg.fillPath()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

// Emit the full iconset
let entries: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
let outDir = URL(fileURLWithPath: "AppIcon.iconset")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
for (name, size) in entries {
    let rep = drawIcon(size: size)
    try! rep.representation(using: .png, properties: [:])!
        .write(to: outDir.appendingPathComponent(name))
}
print("Wrote AppIcon.iconset")
