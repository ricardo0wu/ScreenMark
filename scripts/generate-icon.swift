#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/AppIcon.iconset"
let previewPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
let fm = FileManager.default
try fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func renderSciFiIcon(size: Int) -> CGImage? {
    let s = CGFloat(size)
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let cs = CGColorSpaceCreateDeviceRGB()

    // Apple macOS HIG icon canvas: ~80.5% squircle centered with soft drop shadow
    let margin = s * 0.097
    let cardRect = CGRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let corner = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // 1. Soft outer ambient shadow beneath squircle
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.042, color: color(0, 0, 0, 0.50))
    ctx.setFillColor(color(0.03, 0.05, 0.11, 1.0))
    ctx.addPath(cardPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip all interior artwork inside squircle
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // 2. Deep obsidian-space gradient background
    let bgColors = [
        color(0.025, 0.045, 0.105, 1.0),
        color(0.045, 0.095, 0.215, 1.0),
        color(0.030, 0.055, 0.135, 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // 3. Ambient cyan & violet radial energy glows
    if let cyanGlow = CGGradient(
        colorsSpace: cs,
        colors: [color(0.0, 0.85, 1.0, 0.34), color(0.0, 0.55, 1.0, 0.08), color(0.0, 0.0, 0.0, 0.0)] as CFArray,
        locations: [0.0, 0.48, 1.0]
    ) {
        ctx.drawRadialGradient(
            cyanGlow,
            startCenter: CGPoint(x: s * 0.38, y: s * 0.56),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.38, y: s * 0.56),
            endRadius: s * 0.44,
            options: []
        )
    }
    if let violetGlow = CGGradient(
        colorsSpace: cs,
        colors: [color(0.68, 0.22, 1.0, 0.30), color(1.0, 0.18, 0.58, 0.10), color(0.0, 0.0, 0.0, 0.0)] as CFArray,
        locations: [0.0, 0.50, 1.0]
    ) {
        ctx.drawRadialGradient(
            violetGlow,
            startCenter: CGPoint(x: s * 0.68, y: s * 0.36),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.68, y: s * 0.36),
            endRadius: s * 0.38,
            options: []
        )
    }

    // 4. Subtle sci-fi micro-grid (visible cleanly at >= 64px)
    if size >= 64 {
        ctx.saveGState()
        let step = cardRect.width / 10.0
        ctx.setStrokeColor(color(0.35, 0.78, 1.0, 0.065))
        ctx.setLineWidth(max(0.75, s * 0.0018))
        for i in 1..<10 {
            let x = cardRect.minX + CGFloat(i) * step
            let y = cardRect.minY + CGFloat(i) * step
            ctx.move(to: CGPoint(x: x, y: cardRect.minY))
            ctx.addLine(to: CGPoint(x: x, y: cardRect.maxY))
            ctx.move(to: CGPoint(x: cardRect.minX, y: y))
            ctx.addLine(to: CGPoint(x: cardRect.maxX, y: y))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    // 5. Holographic HUD Targeting Reticle / Spotlight Rings
    let reticleCenter = CGPoint(x: s * 0.45, y: s * 0.51)
    let outerR = s * 0.265
    let innerR = s * 0.195

    // Outer dashed orbital ring
    ctx.saveGState()
    ctx.setStrokeColor(color(0.18, 0.88, 1.0, 0.42))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.setLineDash(phase: 0, lengths: [s * 0.032, s * 0.022])
    ctx.strokeEllipse(in: CGRect(x: reticleCenter.x - outerR, y: reticleCenter.y - outerR, width: outerR * 2, height: outerR * 2))
    ctx.restoreGState()

    // Glowing cyan precision ring with bloom
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.030, color: color(0.0, 0.92, 1.0, 0.85))
    ctx.setStrokeColor(color(0.24, 0.94, 1.0, 0.92))
    ctx.setLineWidth(max(1.4, s * 0.015))
    ctx.strokeEllipse(in: CGRect(x: reticleCenter.x - innerR, y: reticleCenter.y - innerR, width: innerR * 2, height: innerR * 2))
    ctx.restoreGState()

    // 4 Precision Crosshair Ticks around reticle
    ctx.saveGState()
    ctx.setStrokeColor(color(0.55, 0.96, 1.0, 0.85))
    ctx.setLineWidth(max(1.0, s * 0.010))
    ctx.setLineCap(.round)
    let tickIn = innerR - s * 0.020
    let tickOut = outerR + s * 0.022
    for angle in [0.0, Double.pi / 2.0, Double.pi, 3.0 * Double.pi / 2.0] {
        let ux = CGFloat(cos(angle))
        let uy = CGFloat(sin(angle))
        ctx.move(to: CGPoint(x: reticleCenter.x + ux * tickIn, y: reticleCenter.y + uy * tickIn))
        ctx.addLine(to: CGPoint(x: reticleCenter.x + ux * tickOut, y: reticleCenter.y + uy * tickOut))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // 6. Luminous Neon Vector Laser Trail (Sweeping S-Curve feeding cleanly into pointer tail)
    let curve = CGMutablePath()
    curve.move(to: CGPoint(x: s * 0.21, y: s * 0.30))
    curve.addCurve(
        to: CGPoint(x: s * 0.655, y: s * 0.565),
        control1: CGPoint(x: s * 0.35, y: s * 0.72),
        control2: CGPoint(x: s * 0.52, y: s * 0.30)
    )

    // Wide neon bloom halo behind trail
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.045, color: color(0.0, 0.88, 1.0, 0.90))
    let bloomPath = curve.copy(
        strokingWithWidth: max(2.2, s * 0.084),
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4
    )
    ctx.addPath(bloomPath)
    ctx.clip()
    let trailColors = [
        color(0.00, 0.96, 1.00, 1.0), // Electric Cyan
        color(0.32, 0.52, 1.00, 1.0), // Hyper Blue
        color(0.84, 0.22, 0.96, 1.0), // Neon Violet
        color(1.00, 0.34, 0.48, 1.0)  // Laser Coral
    ] as CFArray
    if let trailGrad = CGGradient(colorsSpace: cs, colors: trailColors, locations: [0.0, 0.36, 0.72, 1.0]) {
        ctx.drawLinearGradient(
            trailGrad,
            start: CGPoint(x: s * 0.20, y: s * 0.30),
            end: CGPoint(x: s * 0.74, y: s * 0.68),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // White-hot crisp inner laser filament
    ctx.saveGState()
    ctx.setStrokeColor(color(0.95, 0.99, 1.0, 0.82))
    ctx.setLineWidth(max(1.0, s * 0.022))
    ctx.setLineCap(.round)
    ctx.addPath(curve)
    ctx.strokePath()
    ctx.restoreGState()

    // 7. Sleek Futuristic Glass-Metallic Pointer / Laser Stylus Head
    let tipPoint = CGPoint(x: s * 0.745, y: s * 0.695)
    let pointer = CGMutablePath()
    pointer.move(to: tipPoint)
    pointer.addLine(to: CGPoint(x: s * 0.575, y: s * 0.565))
    pointer.addLine(to: CGPoint(x: s * 0.662, y: s * 0.548))
    pointer.addLine(to: CGPoint(x: s * 0.715, y: s * 0.455))
    pointer.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.028, color: color(0.0, 0.0, 0.0, 0.65))
    ctx.addPath(pointer)
    ctx.clip()
    let metalColors = [
        color(1.00, 1.00, 1.00, 1.0),
        color(0.76, 0.92, 1.00, 1.0),
        color(0.42, 0.64, 0.94, 1.0)
    ] as CFArray
    if let metalGrad = CGGradient(colorsSpace: cs, colors: metalColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            metalGrad,
            start: tipPoint,
            end: CGPoint(x: s * 0.62, y: s * 0.46),
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp neon edge on pointer
    ctx.saveGState()
    ctx.setStrokeColor(color(1.0, 1.0, 1.0, 0.95))
    ctx.setLineWidth(max(0.8, s * 0.008))
    ctx.setLineJoin(.round)
    ctx.addPath(pointer)
    ctx.strokePath()
    ctx.restoreGState()

    // Electric cyan star-spark at laser tip
    ctx.saveGState()
    if let sparkGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(1.0, 1.0, 1.0, 1.0), color(0.15, 0.95, 1.0, 0.85), color(0.15, 0.95, 1.0, 0.0)] as CFArray,
        locations: [0.0, 0.35, 1.0]
    ) {
        ctx.drawRadialGradient(
            sparkGrad,
            startCenter: tipPoint,
            startRadius: 0,
            endCenter: tipPoint,
            endRadius: s * 0.085,
            options: []
        )
    }
    ctx.restoreGState()

    // 8. Top glass sheen & crisp futuristic bezel border
    if let sheenGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(1.0, 1.0, 1.0, 0.22), color(1.0, 1.0, 1.0, 0.0)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.midY + cardRect.height * 0.12),
            options: []
        )
    }
    ctx.restoreGState() // End squircle clip

    // Specular outer rim around squircle
    ctx.saveGState()
    ctx.setStrokeColor(color(0.45, 0.88, 1.0, 0.42))
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.addPath(cardPath)
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()
}

for (filename, size) in specs {
    guard let img = renderSciFiIcon(size: size) else {
        fatalError("Failed to render \(filename)")
    }
    let url = URL(fileURLWithPath: outputDir).appendingPathComponent(filename)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Failed to create image destination for \(filename)")
    }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to write \(filename)")
    }
    if let previewPath, filename == "icon_512x512@2x.png" {
        let previewURL = URL(fileURLWithPath: previewPath)
        if let pDest = CGImageDestinationCreateWithURL(previewURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(pDest, img, nil)
            CGImageDestinationFinalize(pDest)
        }
    }
}
print("Generated sci-fi tech iconset in \(outputDir)")
