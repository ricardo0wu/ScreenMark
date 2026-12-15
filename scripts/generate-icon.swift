#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/AppIcon.iconset"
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

func renderIcon(size: Int) -> CGImage? {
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

    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let corner = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Background gradient (deep indigo -> vibrant blue)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()
    let cs = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(srgbRed: 0.09, green: 0.12, blue: 0.24, alpha: 1.0),
        CGColor(srgbRed: 0.14, green: 0.28, blue: 0.62, alpha: 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: 0, y: s),
            end: CGPoint(x: s, y: 0),
            options: []
        )
    }

    // Glowing cursor halo circle
    let haloRect = CGRect(x: s * 0.20, y: s * 0.22, width: s * 0.44, height: s * 0.44)
    ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.80, blue: 0.12, alpha: 0.30))
    ctx.fillEllipse(in: haloRect)
    ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.72, blue: 0.05, alpha: 0.92))
    ctx.setLineWidth(max(1.5, s * 0.024))
    ctx.strokeEllipse(in: haloRect)

    // Vibrant gradient swoosh curve (Presentify signature)
    let curve = CGMutablePath()
    curve.move(to: CGPoint(x: s * 0.24, y: s * 0.34))
    curve.addCurve(
        to: CGPoint(x: s * 0.78, y: s * 0.68),
        control1: CGPoint(x: s * 0.42, y: s * 0.74),
        control2: CGPoint(x: s * 0.60, y: s * 0.30)
    )
    let stroked = curve.copy(
        strokingWithWidth: max(2.0, s * 0.082),
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4
    )
    ctx.saveGState()
    ctx.addPath(stroked)
    ctx.clip()
    let strokeColors = [
        CGColor(srgbRed: 1.0, green: 0.24, blue: 0.44, alpha: 1.0),
        CGColor(srgbRed: 1.0, green: 0.62, blue: 0.14, alpha: 1.0),
        CGColor(srgbRed: 0.22, green: 0.92, blue: 0.68, alpha: 1.0)
    ] as CFArray
    if let strokeGrad = CGGradient(colorsSpace: cs, colors: strokeColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawLinearGradient(
            strokeGrad,
            start: CGPoint(x: s * 0.2, y: s * 0.3),
            end: CGPoint(x: s * 0.82, y: s * 0.72),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // Crisp white cursor pointer tip
    let tip = CGMutablePath()
    tip.move(to: CGPoint(x: s * 0.78, y: s * 0.70))
    tip.addLine(to: CGPoint(x: s * 0.66, y: s * 0.52))
    tip.addLine(to: CGPoint(x: s * 0.75, y: s * 0.55))
    tip.addLine(to: CGPoint(x: s * 0.82, y: s * 0.49))
    tip.closeSubpath()
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96))
    ctx.addPath(tip)
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle rim border
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1.0, s * 0.014))
    ctx.addPath(cardPath)
    ctx.strokePath()

    return ctx.makeImage()
}

for (filename, size) in specs {
    guard let img = renderIcon(size: size) else {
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
}
print("Generated iconset in \(outputDir)")
