// Draws the YN Scribe app icon: an evaluation form with a row of trait-grade
// boxes, one marked in gold, on a navy field.
// swiftc tools/app_icon/make_icon.swift -o /tmp/make_icon && /tmp/make_icon apps/ynscribe-apple/YNScribe/Assets.xcassets/AppIcon.appiconset
import AppKit
import CoreGraphics

let S: CGFloat = 1024
enum Variant { case light, dark, tinted }

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func draw(_ v: Variant, _ ctx: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // Flip so y grows downward, like a page.
    ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)

    // Background (full bleed; the system applies the corner mask).
    switch v {
    case .light:
        let g = CGGradient(colorsSpace: space, colors: [rgb(0x1E3A6E), rgb(0x0A1A3A)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: S), options: [])
    case .dark:
        let g = CGGradient(colorsSpace: space, colors: [rgb(0x1A1F2B), rgb(0x05070C)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: S), options: [])
    case .tinted:
        ctx.setFillColor(rgb(0x000000)); ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))
    }

    let paper: CGColor, ink: CGColor, line: CGColor, header: CGColor, gold: CGColor, box: CGColor
    switch v {
    case .light:
        paper = rgb(0xF7F5EE); ink = rgb(0x0F2550); line = rgb(0x0F2550, 0.22); header = rgb(0x0F2550)
        gold = rgb(0xE0A82E); box = rgb(0x0F2550, 0.55)
    case .dark:
        paper = rgb(0x2A3346); ink = rgb(0xC9D6F0); line = rgb(0xC9D6F0, 0.25); header = rgb(0x4F78C2)
        gold = rgb(0xF2B93B); box = rgb(0xC9D6F0, 0.6)
    case .tinted:
        paper = rgb(0xFFFFFF, 0.18); ink = rgb(0xFFFFFF, 0.9); line = rgb(0xFFFFFF, 0.35); header = rgb(0xFFFFFF, 0.75)
        gold = rgb(0xFFFFFF); box = rgb(0xFFFFFF, 0.7)
    }

    // The sheet.
    let sheet = CGRect(x: 232, y: 168, width: 560, height: 700)
    if v == .light {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 40, color: rgb(0x000000, 0.45))
        ctx.addPath(CGPath(roundedRect: sheet, cornerWidth: 40, cornerHeight: 40, transform: nil))
        ctx.setFillColor(paper); ctx.fillPath()
        ctx.restoreGState()
    } else {
        ctx.addPath(CGPath(roundedRect: sheet, cornerWidth: 40, cornerHeight: 40, transform: nil))
        ctx.setFillColor(paper); ctx.fillPath()
    }

    // Header band.
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: sheet, cornerWidth: 40, cornerHeight: 40, transform: nil)); ctx.clip()
    ctx.setFillColor(header); ctx.fill(CGRect(x: sheet.minX, y: sheet.minY, width: sheet.width, height: 120))
    ctx.restoreGState()
    // Two short "title" bars in the header, in paper color.
    ctx.setFillColor(v == .tinted ? rgb(0x000000, 0.6) : paper)
    for (x, w) in [(CGFloat(292), CGFloat(220)), (CGFloat(292 + 240), CGFloat(110))] {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: sheet.minY + 48, width: w, height: 26), cornerWidth: 13, cornerHeight: 13, transform: nil))
        ctx.fillPath()
    }

    // Text lines.
    ctx.setFillColor(line)
    var y = sheet.minY + 172
    for w in [440, 380, 420] as [CGFloat] {
        ctx.addPath(CGPath(roundedRect: CGRect(x: 292, y: y, width: w, height: 22), cornerWidth: 11, cornerHeight: 11, transform: nil))
        ctx.fillPath(); y += 52
    }

    // Trait-grade row: five boxes, the fourth marked.
    let boxSize: CGFloat = 72, gap: CGFloat = 20
    let rowW = 5 * boxSize + 4 * gap
    let x0 = sheet.midX - rowW / 2, by = sheet.minY + 370
    for i in 0..<5 {
        let r = CGRect(x: x0 + CGFloat(i) * (boxSize + gap), y: by, width: boxSize, height: boxSize)
        let p = CGPath(roundedRect: r, cornerWidth: 14, cornerHeight: 14, transform: nil)
        if i == 3 {
            ctx.addPath(p); ctx.setFillColor(gold); ctx.fillPath()
            // Check mark.
            ctx.setStrokeColor(v == .tinted ? rgb(0x000000) : (v == .light ? ink : rgb(0x10141C)))
            ctx.setLineWidth(12); ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.move(to: CGPoint(x: r.minX + 18, y: r.midY + 2))
            ctx.addLine(to: CGPoint(x: r.minX + 31, y: r.maxY - 18))
            ctx.addLine(to: CGPoint(x: r.maxX - 16, y: r.minY + 18))
            ctx.strokePath()
        } else {
            ctx.addPath(p); ctx.setStrokeColor(box); ctx.setLineWidth(8); ctx.strokePath()
        }
    }

    // More lines below.
    ctx.setFillColor(line)
    y = by + boxSize + 62
    for w in [440, 300] as [CGFloat] {
        ctx.addPath(CGPath(roundedRect: CGRect(x: 292, y: y, width: w, height: 22), cornerWidth: 11, cornerHeight: 11, transform: nil))
        ctx.fillPath(); y += 52
    }

    // Gold star badge, bottom-right of the sheet.
    let c = CGPoint(x: sheet.maxX - 20, y: sheet.maxY - 30), R: CGFloat = 96, r: CGFloat = 40
    ctx.addArc(center: c, radius: R + 14, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.setFillColor(v == .light ? rgb(0x0A1A3A) : (v == .dark ? rgb(0x05070C) : rgb(0x000000))); ctx.fillPath()
    ctx.addArc(center: c, radius: R, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.setFillColor(gold); ctx.fillPath()
    let star = CGMutablePath()
    for k in 0..<10 {
        let a = -CGFloat.pi / 2 + CGFloat(k) * .pi / 5
        let rad = k % 2 == 0 ? R * 0.68 : r * 0.72
        let p = CGPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad)
        k == 0 ? star.move(to: p) : star.addLine(to: p)
    }
    star.closeSubpath()
    ctx.addPath(star)
    ctx.setFillColor(v == .light ? rgb(0x0F2550) : (v == .dark ? rgb(0x10141C) : rgb(0x000000))); ctx.fillPath()
}

func render(_ v: Variant, size: Int, to url: URL) {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: v == .tinted ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(size) / S, y: CGFloat(size) / S)
    draw(v, ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
render(.light, size: 1024, to: out.appendingPathComponent("AppIcon.png"))
render(.dark, size: 1024, to: out.appendingPathComponent("AppIcon-Dark.png"))
render(.tinted, size: 1024, to: out.appendingPathComponent("AppIcon-Tinted.png"))
