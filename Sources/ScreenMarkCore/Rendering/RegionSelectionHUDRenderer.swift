import CoreGraphics
import CoreText
import Foundation

public enum RegionSelectionHUDRenderer {
    public static func render(
        in ctx: CGContext,
        bounds: CGRect,
        selectionRect: Rect2D?,
        scale: Double = 2.0,
        isAdjusting: Bool = false,
        hoveredWindowRect: Rect2D? = nil,
        magnifierCursor: Point2D? = nil,
        sampledColor: SampledColor? = nil
    ) {
        ctx.saveGState()
        let dimColor = RGBAColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 0.44).cgColor

        if let hovered = hoveredWindowRect {
            ctx.saveGState()
            ctx.setStrokeColor(RGBAColor(hex: 0x38B6FF, alpha: 0.72).cgColor)
            ctx.setLineWidth(1.8)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.stroke(hovered.cgRect)
            ctx.restoreGState()
        }

        if let sel = selectionRect, sel.width >= 2, sel.height >= 2 {
            let fullPath = CGMutablePath()
            fullPath.addRect(bounds)
            fullPath.addRect(sel.cgRect)
            ctx.addPath(fullPath)
            ctx.setFillColor(dimColor)
            ctx.fillPath(using: .evenOdd)

            let borderBlue = RGBAColor(hex: 0x38B6FF, alpha: 0.96)
            ctx.setStrokeColor(RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.35).cgColor)
            ctx.setLineWidth(2.4)
            ctx.stroke(sel.cgRect.insetBy(dx: -0.5, dy: -0.5))

            ctx.setStrokeColor(borderBlue.cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(sel.cgRect)

            let arm = min(14.0, min(sel.cgRect.width, sel.cgRect.height) * 0.28)
            let bracketColor = RGBAColor(hex: 0x24A8FF, alpha: 1.0)
            ctx.saveGState()
            ctx.setStrokeColor(bracketColor.cgColor)
            ctx.setLineWidth(3.0)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            let r = sel.cgRect
            // Bottom-left
            ctx.move(to: CGPoint(x: r.minX, y: r.minY + arm))
            ctx.addLine(to: CGPoint(x: r.minX, y: r.minY))
            ctx.addLine(to: CGPoint(x: r.minX + arm, y: r.minY))
            // Bottom-right
            ctx.move(to: CGPoint(x: r.maxX - arm, y: r.minY))
            ctx.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            ctx.addLine(to: CGPoint(x: r.maxX, y: r.minY + arm))
            // Top-left
            ctx.move(to: CGPoint(x: r.minX, y: r.maxY - arm))
            ctx.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            ctx.addLine(to: CGPoint(x: r.minX + arm, y: r.maxY))
            // Top-right
            ctx.move(to: CGPoint(x: r.maxX - arm, y: r.maxY))
            ctx.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            ctx.addLine(to: CGPoint(x: r.maxX, y: r.maxY - arm))
            ctx.strokePath()
            ctx.restoreGState()

            if isAdjusting && r.width >= 36 && r.height >= 36 {
                let hs: CGFloat = 6.0
                let midpoints = [
                    CGPoint(x: r.midX, y: r.minY),
                    CGPoint(x: r.midX, y: r.maxY),
                    CGPoint(x: r.minX, y: r.midY),
                    CGPoint(x: r.maxX, y: r.midY)
                ]
                ctx.setFillColor(RGBAColor.presentifyWhite.cgColor)
                ctx.setStrokeColor(bracketColor.cgColor)
                ctx.setLineWidth(1.2)
                for pt in midpoints {
                    let dot = CGRect(x: pt.x - hs / 2, y: pt.y - hs / 2, width: hs, height: hs)
                    ctx.fillEllipse(in: dot)
                    ctx.strokeEllipse(in: dot)
                }
            }

            let pxW = Int(round(sel.width * max(1.0, scale)))
            let pxH = Int(round(sel.height * max(1.0, scale)))
            let label = "\(pxW) × \(pxH)"
            let pillW: CGFloat = max(92, CGFloat(label.count) * 8.0 + 18)
            let pillH: CGFloat = 24
            var pillX = CGFloat(sel.minX)
            var pillY = CGFloat(sel.maxY) + 8
            if pillY + pillH > bounds.maxY - 8 {
                pillY = CGFloat(sel.maxY) - pillH - 8
            }
            if pillX + pillW > bounds.maxX - 8 {
                pillX = bounds.maxX - pillW - 8
            }
            let pillRect = CGRect(x: max(8, pillX), y: max(8, pillY), width: pillW, height: pillH)
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 7, cornerHeight: 7, transform: nil)
            ctx.setFillColor(RGBAColor(red: 0.10, green: 0.14, blue: 0.20, alpha: 0.88).cgColor)
            ctx.addPath(pillPath)
            ctx.fillPath()
            ctx.setStrokeColor(RGBAColor(hex: 0x38B6FF, alpha: 0.55).cgColor)
            ctx.setLineWidth(0.9)
            ctx.addPath(pillPath)
            ctx.strokePath()
            AnnotationRenderer.renderText(
                label,
                at: Point2D(x: Double(pillRect.minX) + 10, y: Double(pillRect.minY) + 6.5),
                fontSize: 12.5,
                color: .presentifyWhite,
                in: ctx
            )

            if let cursor = magnifierCursor, let color = sampledColor {
                let colorLabel = "\(color.rgbString)  \(color.hexString)"
                let colorPillW: CGFloat = max(156, CGFloat(colorLabel.count) * 6.6 + 20)
                let colorPillH: CGFloat = 22
                var colorX = CGFloat(cursor.x) + 14
                var colorY = CGFloat(cursor.y) + 14
                if colorX + colorPillW > bounds.maxX - 8 { colorX = CGFloat(cursor.x) - colorPillW - 14 }
                if colorY + colorPillH > bounds.maxY - 8 { colorY = CGFloat(cursor.y) - colorPillH - 14 }
                let colorRect = CGRect(x: colorX, y: colorY, width: colorPillW, height: colorPillH)
                let swatch = CGRect(x: colorRect.minX + 6, y: colorRect.minY + 5, width: 12, height: 12)
                ctx.setFillColor(RGBAColor(red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255, alpha: 1).cgColor)
                ctx.fillEllipse(in: swatch)
                let colorPath = CGPath(roundedRect: colorRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.setFillColor(RGBAColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 0.90).cgColor)
                ctx.addPath(colorPath)
                ctx.fillPath()
                AnnotationRenderer.renderText(
                    colorLabel,
                    at: Point2D(x: Double(colorRect.minX) + 22, y: Double(colorRect.minY) + 5),
                    fontSize: 11,
                    color: .presentifyWhite,
                    in: ctx
                )
            }
        } else {
            ctx.setFillColor(dimColor)
            ctx.fill(bounds)

            let hint = L10n.string("canvas.region_capture_hint")
            let hintFont = GeometryEngine.systemSemiboldFont(ofSize: 13)
            let hintAttrs: [CFString: Any] = [kCTFontAttributeName: hintFont]
            let hintAttr = CFAttributedStringCreate(nil, hint as CFString, hintAttrs as CFDictionary)!
            let hintLine = CTLineCreateWithAttributedString(hintAttr)
            let measuredWidth = CGFloat(CTLineGetTypographicBounds(hintLine, nil, nil, nil))
            let pillW: CGFloat = min(max(320, ceil(measuredWidth) + 44), bounds.width - 32)
            let pillH: CGFloat = 34
            let pillRect = CGRect(
                x: bounds.midX - pillW / 2,
                y: bounds.maxY - pillH - 36,
                width: pillW,
                height: pillH
            )
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 17, cornerHeight: 17, transform: nil)
            ctx.setFillColor(RGBAColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 0.88).cgColor)
            ctx.addPath(pillPath)
            ctx.fillPath()
            ctx.setStrokeColor(RGBAColor(hex: 0x38B6FF, alpha: 0.50).cgColor)
            ctx.setLineWidth(1.0)
            ctx.addPath(pillPath)
            ctx.strokePath()
            AnnotationRenderer.renderText(
                hint,
                at: Point2D(x: Double(pillRect.midX - measuredWidth / 2), y: Double(pillRect.minY) + 11),
                fontSize: 13,
                color: .presentifyWhite,
                in: ctx
            )
        }
        ctx.restoreGState()
    }
}
