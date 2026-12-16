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

/// Builds a sleek, slightly rounded symmetric pointer polygon oriented along `angle`
/// with its notch cleanly centered at `notchPoint`.
func makeSymmetricPointerPath(tip: CGPoint, angle: CGFloat, length: CGFloat, halfWidth: CGFloat, notchDepth: CGFloat) -> CGPath {
    let ux = cos(angle)
    let uy = sin(angle)
    let px = -uy
    let py = ux

    let baseCenter = CGPoint(x: tip.x - ux * length, y: tip.y - uy * length)
    let leftWing = CGPoint(x: baseCenter.x + px * halfWidth, y: baseCenter.y + py * halfWidth)
    let rightWing = CGPoint(x: baseCenter.x - px * halfWidth, y: baseCenter.y - py * halfWidth)
    let notch = CGPoint(x: baseCenter.x + ux * notchDepth, y: baseCenter.y + uy * notchDepth)

    let path = CGMutablePath()
    path.move(to: tip)
    path.addLine(to: leftWing)
    path.addLine(to: notch)
    path.addLine(to: rightWing)
    path.closeSubpath()
    return path
}

/// Minimalist 3-color macOS App Icon:
/// 1. Deep Graphite Slate (#161920 -> #232833)
/// 2. Apple Azure Blue (#1D8FFF -> #38A8FF)
/// 3. Crisp Pure White (#FFFFFF)
func renderMinimalIcon(size: Int) -> CGImage? {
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

    // Apple macOS HIG squircle canvas (~80.5% centered with soft ambient shadow)
    let margin = s * 0.097
    let cardRect = CGRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let corner = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // 1. Soft macOS elevation drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.016), blur: s * 0.036, color: color(0, 0, 0, 0.36))
    ctx.setFillColor(color(0.094, 0.110, 0.141, 1.0))
    ctx.addPath(cardPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip interior artwork to squircle
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // 2. Calm deep graphite-slate surface (Color 1)
    let bgColors = [
        color(0.155, 0.180, 0.224, 1.0), // Top graphite
        color(0.086, 0.102, 0.133, 1.0)  // Bottom charcoal
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle monochrome top-center studio lighting on the graphite surface (same neutral hue)
    if let lightGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(1.0, 1.0, 1.0, 0.065), color(1.0, 1.0, 1.0, 0.0)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawRadialGradient(
            lightGrad,
            startCenter: CGPoint(x: s * 0.50, y: s * 0.62),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.50, y: s * 0.62),
            endRadius: s * 0.44,
            options: []
        )
    }

    // 3. Minimal centered spotlight / annotation ring (subtle translucent white)
    let ringCenter = CGPoint(x: s * 0.485, y: s * 0.500)
    let ringRadius = s * 0.255
    let ringRect = CGRect(
        x: ringCenter.x - ringRadius,
        y: ringCenter.y - ringRadius,
        width: ringRadius * 2,
        height: ringRadius * 2
    )
    ctx.saveGState()
    ctx.setFillColor(color(1.0, 1.0, 1.0, 0.032))
    ctx.fillEllipse(in: ringRect)
    ctx.setStrokeColor(color(1.0, 1.0, 1.0, 0.20))
    ctx.setLineWidth(max(1.2, s * 0.017))
    ctx.strokeEllipse(in: ringRect)
    ctx.restoreGState()

    // 4. Clean sweeping Azure Blue annotation curve (Color 2) flowing directly into pointer notch
    let tipPoint = CGPoint(x: s * 0.745, y: s * 0.715)
    let angle: CGFloat = 0.72 // ~41 degrees up-right
    let pointerLen = s * 0.225
    let pointerHalfW = s * 0.108
    let notchDepth = s * 0.056
    let notchPoint = CGPoint(
        x: tipPoint.x - cos(angle) * (pointerLen - notchDepth),
        y: tipPoint.y - sin(angle) * (pointerLen - notchDepth)
    )

    // Smooth S-curve whose end tangent matches the pointer's exact axis angle
    let curveStart = CGPoint(x: s * 0.255, y: s * 0.315)
    let endTangentDist = s * 0.135
    let cp2 = CGPoint(
        x: notchPoint.x - cos(angle) * endTangentDist,
        y: notchPoint.y - sin(angle) * endTangentDist
    )
    let cp1 = CGPoint(x: s * 0.360, y: s * 0.640)

    let curve = CGMutablePath()
    curve.move(to: curveStart)
    curve.addCurve(to: notchPoint, control1: cp1, control2: cp2)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.010), blur: s * 0.024, color: color(0.0, 0.0, 0.0, 0.34))
    let strokeShape = curve.copy(
        strokingWithWidth: max(2.2, s * 0.068),
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4
    )
    ctx.addPath(strokeShape)
    ctx.clip()
    let blueColors = [
        color(0.24, 0.67, 1.00, 1.0), // Sky Azure
        color(0.06, 0.50, 0.98, 1.0)  // Apple Cobalt Blue
    ] as CFArray
    if let blueGrad = CGGradient(colorsSpace: cs, colors: blueColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            blueGrad,
            start: CGPoint(x: s * 0.25, y: s * 0.60),
            end: CGPoint(x: s * 0.68, y: s * 0.36),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // 5. Crisp Pure White symmetric pointer head (Color 3) with smooth rounded corners
    // Use a transparency layer so fill + rounded-join stroke render as one solid white shape with a single clean outer shadow.
    let pointer = makeSymmetricPointerPath(
        tip: tipPoint,
        angle: angle,
        length: pointerLen,
        halfWidth: pointerHalfW,
        notchDepth: notchDepth
    )

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.014), blur: s * 0.028, color: color(0.0, 0.0, 0.0, 0.45))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setFillColor(color(0.99, 0.995, 1.0, 1.0))
    ctx.setStrokeColor(color(0.99, 0.995, 1.0, 1.0))
    ctx.setLineWidth(max(1.0, s * 0.020))
    ctx.setLineJoin(.round)
    ctx.addPath(pointer)
    ctx.drawPath(using: .fillStroke)
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // Subtle hairline inner border for macOS Big Sur/Sequoia polish
    ctx.saveGState()
    let insetRect = cardRect.insetBy(dx: max(0.5, s * 0.005), dy: max(0.5, s * 0.005))
    let insetPath = CGPath(roundedRect: insetRect, cornerWidth: corner - s * 0.005, cornerHeight: corner - s * 0.005, transform: nil)
    ctx.setStrokeColor(color(1.0, 1.0, 1.0, 0.13))
    ctx.setLineWidth(max(0.75, s * 0.009))
    ctx.addPath(insetPath)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // End squircle clip

    return ctx.makeImage()
}

for (filename, size) in specs {
    guard let img = renderMinimalIcon(size: size) else {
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
print("Generated minimalist 3-color iconset in \(outputDir)")
