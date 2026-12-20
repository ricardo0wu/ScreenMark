import CoreGraphics
import Foundation

public enum WhiteboardRenderer {
    public static func render(
        in ctx: CGContext,
        bounds: CGRect,
        settings: AppSettings
    ) {
        let baseColor = settings.whiteboardTheme.backgroundColor(customColor: settings.whiteboardCustomColor)
            .withAlpha(settings.whiteboardOpacity)

        ctx.saveGState()
        ctx.setFillColor(baseColor.cgColor)
        ctx.fill(bounds)

        let patternColor: RGBAColor = settings.whiteboardTheme.isDark
            ? RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.10)
            : RGBAColor(red: 0.1, green: 0.15, blue: 0.25, alpha: 0.10)

        let spacing: CGFloat = 28.0
        switch settings.whiteboardPattern {
        case .none:
            break
        case .dots:
            ctx.setFillColor(patternColor.cgColor)
            var y = spacing
            while y < bounds.height {
                var x = spacing
                while x < bounds.width {
                    ctx.fillEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
                    x += spacing
                }
                y += spacing
            }
        case .grid:
            ctx.setStrokeColor(patternColor.cgColor)
            ctx.setLineWidth(1.0)
            var x = spacing
            while x < bounds.width {
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: bounds.height))
                x += spacing
            }
            var y = spacing
            while y < bounds.height {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: bounds.width, y: y))
                y += spacing
            }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}
