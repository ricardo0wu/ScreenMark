import CoreGraphics
import Foundation

public struct CursorEffectsRenderInput: Sendable {
    public var cursorPointInView: Point2D?
    public var isCursorHighlightActive: Bool
    public var cursorHighlightAlphaMultiplier: Double
    public var isSpotlightActive: Bool
    public var isZoomActive: Bool
    public var ripples: [ClickRipple]
    public var isLaserPointerActive: Bool
    public var laserTrail: [LaserTrailPoint]
    public var keystrokeEntries: [KeystrokeDisplayEntry]
    public var screenOriginInGlobal: Point2D
    public var now: TimeInterval

    public init(
        cursorPointInView: Point2D?,
        isCursorHighlightActive: Bool,
        cursorHighlightAlphaMultiplier: Double = 1.0,
        isSpotlightActive: Bool,
        isZoomActive: Bool,
        ripples: [ClickRipple] = [],
        isLaserPointerActive: Bool = false,
        laserTrail: [LaserTrailPoint] = [],
        keystrokeEntries: [KeystrokeDisplayEntry] = [],
        screenOriginInGlobal: Point2D = Point2D(x: 0, y: 0),
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) {
        self.cursorPointInView = cursorPointInView
        self.isCursorHighlightActive = isCursorHighlightActive
        self.cursorHighlightAlphaMultiplier = cursorHighlightAlphaMultiplier
        self.isSpotlightActive = isSpotlightActive
        self.isZoomActive = isZoomActive
        self.ripples = ripples
        self.isLaserPointerActive = isLaserPointerActive
        self.laserTrail = laserTrail
        self.keystrokeEntries = keystrokeEntries
        self.screenOriginInGlobal = screenOriginInGlobal
        self.now = now
    }
}

public enum CursorEffectsRenderer {
    public static func render(
        in ctx: CGContext,
        bounds: CGRect,
        input: CursorEffectsRenderInput,
        settings: AppSettings,
        magnifierImage: CGImage?
    ) {
        // 1. Spotlight (bottom-most cursor effect)
        if input.isSpotlightActive {
            renderSpotlight(
                in: ctx,
                bounds: bounds,
                cursorPoint: input.cursorPointInView,
                settings: settings
            )
        }

        // 2. Cursor highlight halo
        if input.isCursorHighlightActive,
           let cursor = input.cursorPointInView,
           input.cursorHighlightAlphaMultiplier > 0.005 {
            renderCursorHighlight(
                in: ctx,
                center: cursor,
                alphaMultiplier: input.cursorHighlightAlphaMultiplier,
                settings: settings
            )
        }

        // 3. Laser pointer fading trail
        if input.isLaserPointerActive, !input.laserTrail.isEmpty {
            renderLaserTrail(in: ctx, points: input.laserTrail, now: input.now)
        }

        // 4. Click ripple animations
        if settings.cursorClickAnimationEnabled && (input.isCursorHighlightActive || input.isSpotlightActive || input.isLaserPointerActive) {
            for ripple in input.ripples {
                let progress = ripple.progress(at: input.now)
                guard progress < 1.0 else { continue }
                let localPt = Point2D(
                    x: ripple.screenLocation.x - input.screenOriginInGlobal.x,
                    y: ripple.screenLocation.y - input.screenOriginInGlobal.y
                )
                guard bounds.insetBy(dx: -120, dy: -120).contains(localPt.cgPoint) else { continue }
                renderClickRipple(in: ctx, center: localPt, progress: progress, settings: settings)
            }
        }

        // 5. Magnifier Zoom lens
        if input.isZoomActive, let cursor = input.cursorPointInView {
            renderMagnifier(
                in: ctx,
                center: cursor,
                capturedCrop: magnifierImage,
                settings: settings
            )
        }

        // 6. Keystroke visualizer HUD (bottom-center capsule)
        if !input.keystrokeEntries.isEmpty {
            renderKeystrokeHUD(in: ctx, bounds: bounds, entries: input.keystrokeEntries, now: input.now)
        }

        // 7. Laser dot (top-most presentation pointer)
        if input.isLaserPointerActive, let cursor = input.cursorPointInView {
            renderLaserDot(in: ctx, center: cursor)
        }
    }

    private static func renderLaserTrail(in ctx: CGContext, points: [LaserTrailPoint], now: TimeInterval) {
        guard points.count >= 2 else { return }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let maxAge = 0.85
        for idx in 1..<points.count {
            let a = points[idx - 1]
            let b = points[idx]
            let age = now - b.timestamp
            let alpha = max(0, 1.0 - age / maxAge) * 0.92
            guard alpha > 0.02 else { continue }
            ctx.setStrokeColor(RGBAColor(hex: 0xFF3B30, alpha: alpha).cgColor)
            ctx.setLineWidth(CGFloat(2.5 + alpha * 5.5))
            ctx.move(to: a.location.cgPoint)
            ctx.addLine(to: b.location.cgPoint)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func renderLaserDot(in ctx: CGContext, center: Point2D) {
        ctx.saveGState()
        let r: CGFloat = 6.5
        let dot = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        ctx.setShadow(offset: .zero, blur: 8, color: RGBAColor(hex: 0xFF3B30, alpha: 0.75).cgColor)
        ctx.setFillColor(RGBAColor(hex: 0xFF3B30, alpha: 0.95).cgColor)
        ctx.fillEllipse(in: dot)
        ctx.setStrokeColor(RGBAColor.presentifyWhite.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: dot.insetBy(dx: 0.5, dy: 0.5))
        ctx.restoreGState()
    }

    private static func renderKeystrokeHUD(
        in ctx: CGContext,
        bounds: CGRect,
        entries: [KeystrokeDisplayEntry],
        now: TimeInterval
    ) {
        let labels = entries.map(\.label).joined(separator: "  ·  ")
        guard !labels.isEmpty else { return }
        let pillW = min(bounds.width - 40, max(180, CGFloat(labels.count) * 8.2 + 36))
        let pillH: CGFloat = 34
        let pillRect = CGRect(x: bounds.midX - pillW / 2, y: 28, width: pillW, height: pillH)
        let path = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
        ctx.saveGState()
        ctx.setFillColor(RGBAColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 0.82).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(RGBAColor(hex: 0x38B6FF, alpha: 0.45).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()
        AnnotationRenderer.renderText(
            labels,
            at: Point2D(x: Double(pillRect.midX - pillW * 0.42), y: Double(pillRect.minY) + 10),
            fontSize: 13,
            color: .presentifyWhite,
            in: ctx
        )
        ctx.restoreGState()
    }

    private static func renderSpotlight(
        in ctx: CGContext,
        bounds: CGRect,
        cursorPoint: Point2D?,
        settings: AppSettings
    ) {
        ctx.saveGState()
        let dimColor = RGBAColor(red: 0, green: 0, blue: 0, alpha: settings.spotlightDimOpacity).cgColor

        guard let center = cursorPoint else {
            ctx.setFillColor(dimColor)
            ctx.fill(bounds)
            ctx.restoreGState()
            return
        }

        let r = settings.spotlightRadius
        let cutoutRect = CGRect(
            x: center.x - r,
            y: center.y - r,
            width: r * 2.0,
            height: r * 2.0
        )

        let fullPath = CGMutablePath()
        fullPath.addRect(bounds)
        let cutoutPath = spotlightPath(in: cutoutRect, shape: settings.spotlightShape)
        fullPath.addPath(cutoutPath)

        ctx.addPath(fullPath)
        ctx.setFillColor(dimColor)
        ctx.fillPath(using: .evenOdd)

        let featherSteps = max(1, min(8, Int(settings.spotlightFeather / 4.0)))
        for step in 0..<featherSteps {
            let ratio = Double(step + 1) / Double(featherSteps)
            let inset = CGFloat(settings.spotlightFeather * (1.0 - ratio) * 0.65)
            let ringRect = cutoutRect.insetBy(dx: inset, dy: inset)
            guard ringRect.width > 4 && ringRect.height > 4 else { continue }
            let ringPath = spotlightPath(in: ringRect, shape: settings.spotlightShape)
            ctx.setStrokeColor(RGBAColor(red: 0, green: 0, blue: 0, alpha: settings.spotlightDimOpacity * 0.14 * ratio).cgColor)
            ctx.setLineWidth(CGFloat(settings.spotlightFeather / Double(featherSteps)))
            ctx.addPath(ringPath)
            ctx.strokePath()
        }

        ctx.setStrokeColor(RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.25).cgColor)
        ctx.setLineWidth(1.5)
        ctx.addPath(cutoutPath)
        ctx.strokePath()

        ctx.restoreGState()
    }

    private static func spotlightPath(in rect: CGRect, shape: SpotlightShape) -> CGPath {
        switch shape {
        case .circle:
            return CGPath(ellipseIn: rect, transform: nil)
        case .squircle:
            let corner = min(rect.width, rect.height) * 0.28
            return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        case .rectangle:
            let wideRect = CGRect(
                x: rect.midX - rect.width * 0.72,
                y: rect.midY - rect.height * 0.42,
                width: rect.width * 1.44,
                height: rect.height * 0.84
            )
            return CGPath(roundedRect: wideRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        }
    }

    private static func renderCursorHighlight(
        in ctx: CGContext,
        center: Point2D,
        alphaMultiplier: Double,
        settings: AppSettings
    ) {
        let size = settings.cursorSize
        let rect = CGRect(
            x: center.x - size / 2.0,
            y: center.y - size / 2.0,
            width: size,
            height: size
        )
        let shapePath = cursorShapePath(in: rect, shape: settings.cursorShape)

        ctx.saveGState()
        ctx.setAlpha(CGFloat(alphaMultiplier))

        ctx.setFillColor(settings.cursorColor.withAlpha(settings.cursorOpacity).cgColor)
        ctx.addPath(shapePath)
        ctx.fillPath()

        if settings.cursorBorderWidth > 0.2 {
            ctx.setStrokeColor(settings.cursorBorderColor.cgColor)
            ctx.setLineWidth(CGFloat(settings.cursorBorderWidth))
            ctx.addPath(shapePath)
            ctx.strokePath()
        }

        ctx.restoreGState()
    }

    private static func cursorShapePath(in rect: CGRect, shape: CursorHighlightShape) -> CGPath {
        switch shape {
        case .circle:
            return CGPath(ellipseIn: rect, transform: nil)
        case .squircle:
            let radius = min(rect.width, rect.height) * 0.30
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case .rhombus:
            let path = CGMutablePath()
            path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.closeSubpath()
            return path
        }
    }

    private static func renderClickRipple(
        in ctx: CGContext,
        center: Point2D,
        progress: Double,
        settings: AppSettings
    ) {
        let eased = 1.0 - pow(1.0 - progress, 3.0)
        let startSize = settings.cursorSize * 0.72
        let endSize = settings.cursorSize * 1.85
        let currentSize = startSize + (endSize - startSize) * eased
        let rect = CGRect(
            x: center.x - currentSize / 2.0,
            y: center.y - currentSize / 2.0,
            width: currentSize,
            height: currentSize
        )
        let alpha = (1.0 - progress) * 0.85

        ctx.saveGState()
        ctx.setStrokeColor(settings.cursorBorderColor.withAlpha(alpha).cgColor)
        ctx.setLineWidth(CGFloat(max(1.5, 4.0 * (1.0 - progress))))
        ctx.addPath(cursorShapePath(in: rect, shape: settings.cursorShape))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func renderMagnifier(
        in ctx: CGContext,
        center: Point2D,
        capturedCrop: CGImage?,
        settings: AppSettings
    ) {
        let size = settings.zoomLensSize
        let lensRect = CGRect(
            x: center.x - size / 2.0,
            y: center.y - size / 2.0,
            width: size,
            height: size
        )
        let lensPath: CGPath = {
            switch settings.zoomShape {
            case .circle:
                return CGPath(ellipseIn: lensRect, transform: nil)
            case .roundedRectangle:
                return CGPath(roundedRect: lensRect, cornerWidth: 24, cornerHeight: 24, transform: nil)
            }
        }()

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -8),
            blur: 20,
            color: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.42).cgColor
        )
        ctx.setFillColor(RGBAColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 0.92).cgColor)
        ctx.addPath(lensPath)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(lensPath)
        ctx.clip()

        if let image = capturedCrop {
            ctx.interpolationQuality = .high
            ctx.draw(image, in: lensRect)
        } else {
            ctx.setFillColor(RGBAColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 0.92).cgColor)
            ctx.fill(lensRect)
            AnnotationRenderer.renderText(
                L10n.string("canvas.magnifier_permission_prompt"),
                at: Point2D(x: lensRect.minX + 26, y: lensRect.midY + 8),
                fontSize: 13.5,
                color: .presentifyWhite,
                in: ctx
            )
        }

        if settings.zoomShowCrosshair {
            ctx.setStrokeColor(RGBAColor(hex: 0x0A84FF, alpha: 0.65).cgColor)
            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: lensRect.midX - 12, y: lensRect.midY))
            ctx.addLine(to: CGPoint(x: lensRect.midX + 12, y: lensRect.midY))
            ctx.move(to: CGPoint(x: lensRect.midX, y: lensRect.midY - 12))
            ctx.addLine(to: CGPoint(x: lensRect.midX, y: lensRect.midY + 12))
            ctx.strokePath()
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setStrokeColor(RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.92).cgColor)
        ctx.setLineWidth(3.0)
        ctx.addPath(lensPath)
        ctx.strokePath()

        ctx.setStrokeColor(RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.35).cgColor)
        ctx.setLineWidth(1.0)
        let innerRect = lensRect.insetBy(dx: 2.0, dy: 2.0)
        let innerPath: CGPath = settings.zoomShape == .circle
            ? CGPath(ellipseIn: innerRect, transform: nil)
            : CGPath(roundedRect: innerRect, cornerWidth: 22, cornerHeight: 22, transform: nil)
        ctx.addPath(innerPath)
        ctx.strokePath()

        let badgeText = String(format: "%.1f×", settings.zoomLevel)
        let badgeWidth: CGFloat = 44
        let badgeHeight: CGFloat = 20
        let badgeRect = CGRect(
            x: lensRect.midX - badgeWidth / 2,
            y: lensRect.minY - badgeHeight / 2 + 2,
            width: badgeWidth,
            height: badgeHeight
        )
        let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.setFillColor(RGBAColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 0.86).cgColor)
        ctx.addPath(badgePath)
        ctx.fillPath()
        ctx.setStrokeColor(RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.35).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(badgePath)
        ctx.strokePath()
        AnnotationRenderer.renderText(
            badgeText,
            at: Point2D(x: Double(badgeRect.minX) + 8, y: Double(badgeRect.minY) + 5.5),
            fontSize: 11.5,
            color: .presentifyWhite,
            in: ctx
        )
        ctx.restoreGState()
    }
}
