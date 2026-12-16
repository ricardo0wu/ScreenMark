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

/// Centered Natural Titanium 3-color macOS App Icon (2C):
/// 1. Warm Carbon Obsidian background
/// 2. Natural Titanium brushed gray-silver reticle & curve
/// 3. Warm Ivory White metallic pointer & highlights
func renderNaturalTitaniumIcon(size: Int) -> CGImage? {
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

    // Apple macOS HIG squircle canvas (~80.5% centered)
    let margin = s * 0.097
    let cardRect = CGRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let corner = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // 1. Soft outer ambient drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.040, color: color(0, 0, 0, 0.44))
    ctx.setFillColor(color(0.090, 0.087, 0.083, 1.0))
    ctx.addPath(cardPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip interior artwork to squircle
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // 2. Warm carbon-obsidian surface gradient
    let bgColors = [
        color(0.128, 0.124, 0.118, 1.0),
        color(0.158, 0.152, 0.145, 1.0),
        color(0.090, 0.087, 0.083, 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.45, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY),
            options: []
        )
    }

    // 3. Dead-centered soft radial studio illumination
    if let glow = CGGradient(
        colorsSpace: cs,
        colors: [
            color(0.90, 0.87, 0.82, 0.11),
            color(0.90, 0.87, 0.82, 0.028),
            color(0.90, 0.87, 0.82, 0.0)
        ] as CFArray,
        locations: [0.0, 0.50, 1.0]
    ) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: s * 0.50, y: s * 0.50),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.50, y: s * 0.50),
            endRadius: s * 0.42,
            options: []
        )
    }

    // 4. Precision micro-grid centered symmetrically on card
    if size >= 64 {
        ctx.saveGState()
        let step = cardRect.width / 10.0
        ctx.setStrokeColor(color(0.98, 0.96, 0.92, 0.042))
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

    // 5. Dead-centered precision reticle (exact center at 50%, 50%)
    let reticleCenter = CGPoint(x: s * 0.50, y: s * 0.50)
    let outerR = s * 0.255
    let innerR = s * 0.188

    // Outer dashed orbital ring
    ctx.saveGState()
    ctx.setStrokeColor(color(0.85, 0.82, 0.78, 0.28))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.setLineDash(phase: 0, lengths: [s * 0.031, s * 0.022])
    ctx.strokeEllipse(in: CGRect(x: reticleCenter.x - outerR, y: reticleCenter.y - outerR, width: outerR * 2, height: outerR * 2))
    ctx.restoreGState()

    // Precision inner ring
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.020, color: color(0.86, 0.83, 0.79, 0.16))
    ctx.setStrokeColor(color(0.86, 0.83, 0.79, 0.68))
    ctx.setLineWidth(max(1.4, s * 0.0145))
    ctx.strokeEllipse(in: CGRect(x: reticleCenter.x - innerR, y: reticleCenter.y - innerR, width: innerR * 2, height: innerR * 2))
    ctx.restoreGState()

    // 4 Symmetric Precision Crosshair Ticks
    ctx.saveGState()
    ctx.setStrokeColor(color(0.91, 0.89, 0.85, 0.72))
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

    // 6. Symmetrically Balanced Sweeping Natural Titanium S-Curve
    let tipPoint = CGPoint(x: s * 0.755, y: s * 0.680)
    let curveStart = CGPoint(x: s * 0.245, y: s * 0.320)
    let curveEnd = CGPoint(x: s * 0.665, y: s * 0.560)

    let curve = CGMutablePath()
    curve.move(to: curveStart)
    curve.addCurve(
        to: curveEnd,
        control1: CGPoint(x: s * 0.375, y: s * 0.705),
        control2: CGPoint(x: s * 0.535, y: s * 0.320)
    )

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.026, color: color(0, 0, 0, 0.36))
    let strokePath = curve.copy(
        strokingWithWidth: max(2.2, s * 0.078),
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4
    )
    ctx.addPath(strokePath)
    ctx.clip()
    let trailColors = [
        color(0.86, 0.83, 0.78, 1.0), // Brushed Natural Titanium highlight
        color(0.60, 0.57, 0.52, 1.0)  // Natural Titanium shadow
    ] as CFArray
    if let trailGrad = CGGradient(colorsSpace: cs, colors: trailColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            trailGrad,
            start: CGPoint(x: s * 0.24, y: s * 0.32),
            end: CGPoint(x: s * 0.72, y: s * 0.66),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // Crisp inner brushed-metal filament
    ctx.saveGState()
    ctx.setStrokeColor(color(0.99, 0.98, 0.95, 0.76))
    ctx.setLineWidth(max(1.0, s * 0.020))
    ctx.setLineCap(.round)
    ctx.addPath(curve)
    ctx.strokePath()
    ctx.restoreGState()

    // 7. Sleek Warm-Ivory Metallic Pointer Head
    let pointer = CGMutablePath()
    pointer.move(to: tipPoint)
    pointer.addLine(to: CGPoint(x: s * 0.585, y: s * 0.562))
    pointer.addLine(to: CGPoint(x: s * 0.672, y: s * 0.542))
    pointer.addLine(to: CGPoint(x: s * 0.722, y: s * 0.448))
    pointer.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.026, color: color(0, 0, 0, 0.52))
    ctx.addPath(pointer)
    ctx.clip()
    let metalColors = [
        color(0.995, 0.990, 0.980, 1.0),
        color(0.92, 0.90, 0.87, 1.0),
        color(0.74, 0.71, 0.67, 1.0)
    ] as CFArray
    if let metalGrad = CGGradient(colorsSpace: cs, colors: metalColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            metalGrad,
            start: tipPoint,
            end: CGPoint(x: s * 0.63, y: s * 0.46),
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp edge highlight on pointer
    ctx.saveGState()
    ctx.setStrokeColor(color(1.00, 0.99, 0.97, 0.94))
    ctx.setLineWidth(max(0.8, s * 0.008))
    ctx.setLineJoin(.round)
    ctx.addPath(pointer)
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle specular glint at pointer tip
    ctx.saveGState()
    if let sparkGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            color(1.00, 0.99, 0.97, 0.76),
            color(0.88, 0.85, 0.80, 0.26),
            color(0.88, 0.85, 0.80, 0.0)
        ] as CFArray,
        locations: [0.0, 0.35, 1.0]
    ) {
        ctx.drawRadialGradient(
            sparkGrad,
            startCenter: tipPoint,
            startRadius: 0,
            endCenter: tipPoint,
            endRadius: s * 0.068,
            options: []
        )
    }
    ctx.restoreGState()

    // 8. Top glass sheen & crisp bezel border
    if let sheenGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(1.0, 1.0, 1.0, 0.13), color(1.0, 1.0, 1.0, 0.0)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.midY + cardRect.height * 0.14),
            options: []
        )
    }
    ctx.restoreGState() // End squircle clip

    // Subtle warm titanium outer rim around squircle
    ctx.saveGState()
    ctx.setStrokeColor(color(0.96, 0.94, 0.90, 0.22))
    ctx.setLineWidth(max(1.0, s * 0.011))
    ctx.addPath(cardPath)
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()
}

for (filename, size) in specs {
    guard let img = renderNaturalTitaniumIcon(size: size) else {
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
print("Generated centered Natural Titanium (2C) iconset in \(outputDir)")
