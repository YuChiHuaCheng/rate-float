import AppKit
import CoreGraphics
import Foundation

func drawIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { fatalError("No graphics context") }

    let s = CGFloat(size)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Standard macOS App Icon canvas proportions (inset ~9.8% around squircle)
    let inset = s * 0.098
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft ambient outer shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.038, color: NSColor.black.withAlphaComponent(0.38).cgColor)
    ctx.setFillColor(NSColor(red: 0.06, green: 0.09, blue: 0.11, alpha: 1).cgColor)
    ctx.addPath(cardPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // 1. Deep obsidian-teal vertical gradient background
    let bgColors = [
        NSColor(red: 0.055, green: 0.085, blue: 0.105, alpha: 1).cgColor,
        NSColor(red: 0.085, green: 0.135, blue: 0.160, alpha: 1).cgColor,
        NSColor(red: 0.070, green: 0.105, blue: 0.130, alpha: 1).cgColor
    ] as CFArray
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.58, 1.0]) {
        ctx.drawLinearGradient(bgGrad, start: CGPoint(x: cardRect.minX, y: cardRect.minY), end: CGPoint(x: cardRect.maxX, y: cardRect.maxY), options: [])
    }

    // 2. Subtle mint emerald atmospheric glow (top-left) + warm gold hint (bottom-right)
    if let mintGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(red: 0.43, green: 0.90, blue: 0.73, alpha: 0.30).cgColor,
            NSColor(red: 0.43, green: 0.90, blue: 0.73, alpha: 0.0).cgColor
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawRadialGradient(
            mintGlow,
            startCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.25, y: cardRect.maxY - cardRect.height * 0.18),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.25, y: cardRect.maxY - cardRect.height * 0.18),
            endRadius: cardRect.width * 0.65,
            options: []
        )
    }

    if let goldGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(red: 1.0, green: 0.78, blue: 0.36, alpha: 0.14).cgColor,
            NSColor(red: 1.0, green: 0.78, blue: 0.36, alpha: 0.0).cgColor
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawRadialGradient(
            goldGlow,
            startCenter: CGPoint(x: cardRect.maxX - cardRect.width * 0.18, y: cardRect.minY + cardRect.height * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.maxX - cardRect.width * 0.18, y: cardRect.minY + cardRect.height * 0.22),
            endRadius: cardRect.width * 0.55,
            options: []
        )
    }

    // 3. Subtle horizontal gridlines for financial chart feel
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.055).cgColor)
    ctx.setLineWidth(max(1, s * 0.0025))
    for frac in [0.27, 0.45, 0.63] {
        let y = cardRect.minY + cardRect.height * frac
        ctx.move(to: CGPoint(x: cardRect.minX + cardRect.width * 0.10, y: y))
        ctx.addLine(to: CGPoint(x: cardRect.maxX - cardRect.width * 0.10, y: y))
    }
    ctx.strokePath()

    // 4. Crisp ascending FX trend curve + soft gradient area fill in bottom half
    let pts: [CGPoint] = [
        CGPoint(x: 0.12, y: 0.25),
        CGPoint(x: 0.28, y: 0.33),
        CGPoint(x: 0.43, y: 0.27),
        CGPoint(x: 0.61, y: 0.43),
        CGPoint(x: 0.75, y: 0.38),
        CGPoint(x: 0.87, y: 0.54)
    ].map { p in
        CGPoint(x: cardRect.minX + cardRect.width * p.x, y: cardRect.minY + cardRect.height * p.y)
    }

    func buildCurvePath() -> CGMutablePath {
        let path = CGMutablePath()
        path.move(to: pts[0])
        for i in 1..<pts.count {
            let prev = pts[i - 1]
            let curr = pts[i]
            let midX = (prev.x + curr.x) / 2
            path.addCurve(to: curr, control1: CGPoint(x: midX, y: prev.y), control2: CGPoint(x: midX, y: curr.y))
        }
        return path
    }

    // Area fill under curve
    let areaPath = buildCurvePath()
    areaPath.addLine(to: CGPoint(x: pts.last!.x, y: cardRect.minY + cardRect.height * 0.08))
    areaPath.addLine(to: CGPoint(x: pts.first!.x, y: cardRect.minY + cardRect.height * 0.08))
    areaPath.closeSubpath()

    ctx.saveGState()
    ctx.addPath(areaPath)
    ctx.clip()
    if let areaGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            NSColor(red: 0.43, green: 0.90, blue: 0.73, alpha: 0.36).cgColor,
            NSColor(red: 0.43, green: 0.90, blue: 0.73, alpha: 0.0).cgColor
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            areaGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.minY + cardRect.height * 0.56),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY + cardRect.height * 0.10),
            options: []
        )
    }
    ctx.restoreGState()

    // Glowing trend stroke
    let curvePath = buildCurvePath()
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.025, color: NSColor(red: 0.43, green: 0.90, blue: 0.73, alpha: 0.65).cgColor)
    ctx.setStrokeColor(NSColor(red: 0.46, green: 0.93, blue: 0.76, alpha: 1.0).cgColor)
    ctx.setLineWidth(max(2.0, s * 0.032))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addPath(curvePath)
    ctx.strokePath()
    ctx.restoreGState()

    // Luminous live endpoint dot
    let endPt = pts.last!
    let haloR = s * 0.056
    ctx.setFillColor(NSColor(red: 0.46, green: 0.93, blue: 0.76, alpha: 0.28).cgColor)
    ctx.fillEllipse(in: CGRect(x: endPt.x - haloR, y: endPt.y - haloR, width: haloR * 2, height: haloR * 2))
    let dotR = s * 0.028
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: endPt.x - dotR, y: endPt.y - dotR, width: dotR * 2, height: dotR * 2))

    // 5. Clean Currency Emblem ("¥" + subtle bidirectional arrows badge) in upper-left/center
    let yenAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: cardRect.width * 0.37, weight: .bold),
        .foregroundColor: NSColor.white.withAlphaComponent(0.95)
    ]
    let yenStr = NSAttributedString(string: "¥", attributes: yenAttrs)
    let yenSize = yenStr.size()
    let yenOrigin = CGPoint(
        x: cardRect.minX + cardRect.width * 0.14,
        y: cardRect.maxY - yenSize.height - cardRect.height * 0.10
    )
    yenStr.draw(at: yenOrigin)

    // Subtle secondary currency pill badge on top-right ("⇄")
    let pillW = cardRect.width * 0.30
    let pillH = cardRect.height * 0.145
    let pillRect = CGRect(
        x: cardRect.maxX - pillW - cardRect.width * 0.12,
        y: cardRect.maxY - pillH - cardRect.height * 0.16,
        width: pillW,
        height: pillH
    )
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
    ctx.setFillColor(NSColor(red: 0.43, green: 0.90, blue: 0.73, alpha: 0.16).cgColor)
    ctx.addPath(pillPath)
    ctx.fillPath()
    ctx.setStrokeColor(NSColor(red: 0.43, green: 0.90, blue: 0.73, alpha: 0.45).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.addPath(pillPath)
    ctx.strokePath()

    let swapAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: pillH * 0.62, weight: .semibold),
        .foregroundColor: NSColor(red: 0.52, green: 0.95, blue: 0.80, alpha: 1.0)
    ]
    let swapStr = NSAttributedString(string: "⇄", attributes: swapAttrs)
    let swapSize = swapStr.size()
    swapStr.draw(at: CGPoint(
        x: pillRect.midX - swapSize.width / 2,
        y: pillRect.midY - swapSize.height / 2 + pillH * 0.03
    ))

    // 6. Crisp inner glass rim border
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.005))
    ctx.addPath(cardPath)
    ctx.strokePath()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let iconsetPath = URL(fileURLWithPath: outDir).appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconsetPath, withIntermediateDirectories: true)

let specs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in specs {
    let rep = drawIcon(size: px)
    guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("PNG encode failed") }
    try png.write(to: iconsetPath.appendingPathComponent(filename))
    if px == 1024 {
        try png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("app-icon.png"))
    }
}
print("Generated iconset at \(iconsetPath.path)")
