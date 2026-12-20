import CoreGraphics
import CoreText
import Foundation
import os

/// Caches pixelated mosaic CGImages by quantized point block size for a given source snapshot
/// so `draw(_:)` never regenerates full-screen offscreen contexts per frame.
public final class MosaicPixelCache: @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var sourceImage: CGImage?
        var imagesByBlockKey: [Int: CGImage] = [:]
        var accessOrder: [Int] = []
        var generationCount: Int = 0
    }

    private let lock = OSAllocatedUnfairLock<State>(initialState: State())
    private let maxEntries: Int

    public init(maxEntries: Int = 8) {
        self.maxEntries = max(1, maxEntries)
    }

    public func setSource(_ image: CGImage?) {
        lock.withLock { state in
            if state.sourceImage === image { return }
            state.sourceImage = image
            state.imagesByBlockKey.removeAll()
            state.accessOrder.removeAll()
        }
    }

    public var hasSource: Bool {
        lock.withLock { $0.sourceImage != nil }
    }

    /// Number of offscreen pixelation passes performed by this cache (useful for performance tests).
    public var generationCount: Int {
        lock.withLock { $0.generationCount }
    }

    public func prewarm(pixelSize: Double, canvasWidth: CGFloat) {
        _ = pixelatedImage(forPixelSize: pixelSize, canvasWidth: canvasWidth)
    }

    public func pixelatedImage(forPixelSize pixelSize: Double, canvasWidth: CGFloat) -> CGImage? {
        guard canvasWidth > 0 else { return nil }
        let cellPt = max(6.0, CGFloat(pixelSize))
        let cacheKey = max(4, Int(round(cellPt)))

        let lookup: (cached: CGImage?, source: CGImage?) = lock.withLock { state in
            if let existing = state.imagesByBlockKey[cacheKey] {
                if let idx = state.accessOrder.firstIndex(of: cacheKey) {
                    state.accessOrder.remove(at: idx)
                    state.accessOrder.append(cacheKey)
                }
                return (existing, nil)
            }
            return (nil, state.sourceImage)
        }

        if let cached = lookup.cached {
            return cached
        }
        guard let source = lookup.source else { return nil }

        let backingScale = max(1.0, CGFloat(source.width) / canvasWidth)
        guard let generated = CanvasRenderer.makePixelatedImage(from: source, blockSizePx: cellPt * backingScale) else {
            return nil
        }

        return lock.withLock { state in
            guard state.sourceImage === source else { return generated }
            if let existing = state.imagesByBlockKey[cacheKey] {
                return existing
            }
            state.imagesByBlockKey[cacheKey] = generated
            state.accessOrder.append(cacheKey)
            state.generationCount += 1
            while state.accessOrder.count > maxEntries {
                let evicted = state.accessOrder.removeFirst()
                state.imagesByBlockKey.removeValue(forKey: evicted)
            }
            return generated
        }
    }
}

public struct CursorEffectsRenderInput: Sendable {
    public var cursorPointInView: Point2D?
    public var isCursorHighlightActive: Bool
    public var cursorHighlightAlphaMultiplier: Double
    public var isSpotlightActive: Bool
    public var isZoomActive: Bool
    public var ripples: [ClickRipple]
    public var screenOriginInGlobal: Point2D
    public var now: TimeInterval

    public init(
        cursorPointInView: Point2D?,
        isCursorHighlightActive: Bool,
        cursorHighlightAlphaMultiplier: Double = 1.0,
        isSpotlightActive: Bool,
        isZoomActive: Bool,
        ripples: [ClickRipple] = [],
        screenOriginInGlobal: Point2D = Point2D(x: 0, y: 0),
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) {
        self.cursorPointInView = cursorPointInView
        self.isCursorHighlightActive = isCursorHighlightActive
        self.cursorHighlightAlphaMultiplier = cursorHighlightAlphaMultiplier
        self.isSpotlightActive = isSpotlightActive
        self.isZoomActive = isZoomActive
        self.ripples = ripples
        self.screenOriginInGlobal = screenOriginInGlobal
        self.now = now
    }
}

public enum CanvasRenderer {
    // MARK: - Whiteboard Background

    public static func renderWhiteboard(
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

    // MARK: - Annotations

    public static func renderAnnotations(
        in ctx: CGContext,
        items: [AnnotationItem],
        draftItem: AnnotationItem?,
        selectionRect: Rect2D?,
        settings: AppSettings,
        now: TimeInterval,
        hoveredItemID: UUID? = nil,
        hoveredMovableID: UUID? = nil,
        selectedItemID: UUID? = nil,
        isDeleteBadgeHovered: Bool = false,
        hiddenItemID: UUID? = nil,
        mosaicSourceImage: CGImage? = nil,
        precomputedMosaicImages: [Int: CGImage] = [:],
        mosaicCache: MosaicPixelCache? = nil,
        canvasBounds: CGRect = .zero
    ) {
        for item in items {
            if item.id == hiddenItemID { continue }
            let alpha = item.effectiveAlpha(at: now)
            guard alpha > 0.005 else { continue }
            if item.id == hoveredItemID {
                let box = GeometryEngine.boundingBox(of: item).expanded(by: 4)
                ctx.saveGState()
                ctx.setFillColor(RGBAColor(hex: 0xFF3B30, alpha: 0.14).cgColor)
                let path = CGPath(roundedRect: box.cgRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(RGBAColor(hex: 0xFF3B30, alpha: 0.85).cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.addPath(path)
                ctx.strokePath()
                ctx.restoreGState()
            } else if item.id == selectedItemID || item.id == hoveredMovableID {
                let isSelected = (item.id == selectedItemID)
                let box = GeometryEngine.boundingBox(of: item).expanded(by: 5)
                ctx.saveGState()
                ctx.setFillColor(RGBAColor(hex: 0x0A84FF, alpha: isSelected ? 0.12 : 0.08).cgColor)
                let path = CGPath(roundedRect: box.cgRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(RGBAColor(hex: 0x0A84FF, alpha: isSelected ? 0.95 : 0.72).cgColor)
                ctx.setLineWidth(isSelected ? 1.8 : 1.4)
                if !isSelected {
                    ctx.setLineDash(phase: 0, lengths: [5, 3])
                }
                ctx.addPath(path)
                ctx.strokePath()
                if isSelected {
                    let handleSize: CGFloat = 6.0
                    let corners = [
                        CGPoint(x: box.minX, y: box.minY),
                        CGPoint(x: box.maxX, y: box.minY),
                        CGPoint(x: box.minX, y: box.maxY)
                    ]
                    ctx.setFillColor(RGBAColor.presentifyWhite.cgColor)
                    ctx.setStrokeColor(RGBAColor(hex: 0x0A84FF).cgColor)
                    ctx.setLineWidth(1.5)
                    for corner in corners {
                        let hr = CGRect(x: corner.x - handleSize / 2, y: corner.y - handleSize / 2, width: handleSize, height: handleSize)
                        ctx.fillEllipse(in: hr)
                        ctx.strokeEllipse(in: hr)
                    }
                }
                ctx.restoreGState()
            }
            renderItem(
                item,
                alpha: alpha,
                settings: settings,
                mosaicSourceImage: mosaicSourceImage,
                precomputedMosaicImages: precomputedMosaicImages,
                mosaicCache: mosaicCache,
                canvasBounds: canvasBounds,
                in: ctx
            )

            // Draw the top-right circular delete (`×`) badge above the rendered artwork when selected
            if item.id == selectedItemID {
                renderSelectionDeleteBadge(for: item, isHovered: isDeleteBadgeHovered, in: ctx)
            }
        }
        if let draft = draftItem {
            renderItem(
                draft,
                alpha: draft.opacity,
                settings: settings,
                mosaicSourceImage: mosaicSourceImage,
                precomputedMosaicImages: precomputedMosaicImages,
                mosaicCache: mosaicCache,
                canvasBounds: canvasBounds,
                in: ctx
            )
        }
        if let sel = selectionRect {
            ctx.saveGState()
            ctx.setFillColor(RGBAColor(hex: 0x0A84FF, alpha: 0.14).cgColor)
            ctx.fill(sel.cgRect)
            ctx.setStrokeColor(RGBAColor(hex: 0x0A84FF, alpha: 0.85).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.stroke(sel.cgRect)
            ctx.restoreGState()
        }
    }

    private static func renderSelectionDeleteBadge(
        for item: AnnotationItem,
        isHovered: Bool,
        in ctx: CGContext
    ) {
        let baseRect = GeometryEngine.selectionDeleteButtonRect(for: item)
        let badgeRect = isHovered ? baseRect.expanded(by: 1.5).cgRect : baseRect.cgRect

        // Translucent frosted white glass circle (subtle macOS aesthetic, no jarring red)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -1.5),
            blur: 5.0,
            color: RGBAColor(red: 0, green: 0, blue: 0, alpha: isHovered ? 0.28 : 0.20).cgColor
        )
        let fillAlpha = isHovered ? 0.88 : 0.66
        ctx.setFillColor(RGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: fillAlpha).cgColor)
        ctx.fillEllipse(in: badgeRect)
        ctx.restoreGState()

        // Hairline rim for crisp separation on both light and dark backgrounds
        ctx.saveGState()
        ctx.setStrokeColor(RGBAColor(red: 0, green: 0, blue: 0, alpha: isHovered ? 0.24 : 0.16).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokeEllipse(in: badgeRect)

        // Subtle inner white specular highlight
        ctx.setStrokeColor(RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.75).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokeEllipse(in: badgeRect.insetBy(dx: 0.9, dy: 0.9))

        // Refined charcoal `×` glyph
        let inset = badgeRect.width * 0.31
        let glyphAlpha = isHovered ? 0.92 : 0.72
        ctx.setStrokeColor(RGBAColor(red: 0.12, green: 0.12, blue: 0.14, alpha: glyphAlpha).cgColor)
        ctx.setLineWidth(1.65)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: badgeRect.minX + inset, y: badgeRect.minY + inset))
        ctx.addLine(to: CGPoint(x: badgeRect.maxX - inset, y: badgeRect.maxY - inset))
        ctx.move(to: CGPoint(x: badgeRect.maxX - inset, y: badgeRect.minY + inset))
        ctx.addLine(to: CGPoint(x: badgeRect.minX + inset, y: badgeRect.maxY - inset))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Downscales a source CGImage by `blockSizePx` so drawing it back with `.none` interpolation
    /// yields crisp, real-pixel mosaic blocks at 60fps.
    public static func makePixelatedImage(from source: CGImage, blockSizePx: CGFloat) -> CGImage? {
        let clampedBlock = max(4.0, blockSizePx)
        let smallW = max(1, Int(round(CGFloat(source.width) / clampedBlock)))
        let smallH = max(1, Int(round(CGFloat(source.height) / clampedBlock)))
        guard let ctx = CGContext(
            data: nil,
            width: smallW,
            height: smallH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: smallW, height: smallH))
        return ctx.makeImage()
    }

    private static func renderMosaic(
        clipPath: CGPath,
        boundingRect: CGRect,
        pixelSize: Double,
        mosaicSourceImage: CGImage?,
        precomputedMosaicImages: [Int: CGImage],
        mosaicCache: MosaicPixelCache?,
        canvasBounds: CGRect,
        in ctx: CGContext
    ) {
        let cellPt = max(6.0, CGFloat(pixelSize))
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()

        let cacheKey = max(4, Int(round(cellPt)))
        let pixelated: CGImage? = {
            if let cached = precomputedMosaicImages[cacheKey] {
                return cached
            }
            if let mosaicCache,
               let cached = mosaicCache.pixelatedImage(forPixelSize: Double(cellPt), canvasWidth: canvasBounds.width) {
                return cached
            }
            if let source = mosaicSourceImage, canvasBounds.width > 0 {
                let backingScale = max(1.0, CGFloat(source.width) / canvasBounds.width)
                return makePixelatedImage(from: source, blockSizePx: cellPt * backingScale)
            }
            return nil
        }()

        if let pixelated, canvasBounds.width > 0, canvasBounds.height > 0 {
            ctx.interpolationQuality = .none
            ctx.draw(pixelated, in: canvasBounds)
        } else {
            // Fallback frosted monochrome pixel-grid mosaic when no background image is available
            let startX = floor(boundingRect.minX / cellPt) * cellPt
            let startY = floor(boundingRect.minY / cellPt) * cellPt
            let endX = boundingRect.maxX + cellPt
            let endY = boundingRect.maxY + cellPt
            var y = startY
            var row = Int(floor(startY / cellPt))
            while y < endY {
                var x = startX
                var col = Int(floor(startX / cellPt))
                while x < endX {
                    let hash = abs((row &* 73856093) ^ (col &* 19349663)) % 4
                    let shade: CGFloat
                    switch hash {
                    case 0: shade = 0.24
                    case 1: shade = 0.36
                    case 2: shade = 0.48
                    default: shade = 0.30
                    }
                    ctx.setFillColor(RGBAColor(red: shade, green: shade + 0.01, blue: shade + 0.03, alpha: 0.94).cgColor)
                    ctx.fill(CGRect(x: x, y: y, width: cellPt, height: cellPt))
                    x += cellPt
                    col += 1
                }
                y += cellPt
                row += 1
            }
        }
        ctx.restoreGState()
    }

    public static func renderItem(
        _ item: AnnotationItem,
        alpha: Double,
        settings: AppSettings,
        mosaicSourceImage: CGImage? = nil,
        precomputedMosaicImages: [Int: CGImage] = [:],
        mosaicCache: MosaicPixelCache? = nil,
        canvasBounds: CGRect = .zero,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        ctx.setAlpha(CGFloat(alpha))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch item.geometry {
        case .freehand(let points):
            let path = GeometryEngine.smoothPath(for: points)
            strokePath(path, style: item.style, lineWidth: item.lineWidth, in: ctx)

        case .highlighter(let points):
            let path = GeometryEngine.smoothPath(for: points)
            ctx.setBlendMode(.normal)
            strokePath(path, style: item.style, lineWidth: item.lineWidth, in: ctx)

        case .line(let start, let end):
            let path = CGMutablePath()
            path.move(to: start.cgPoint)
            path.addLine(to: end.cgPoint)
            strokePath(path, style: item.style, lineWidth: item.lineWidth, in: ctx)

        case .arrow(let start, let end):
            let geo = GeometryEngine.arrowGeometry(from: start, to: end, lineWidth: item.lineWidth)
            let shaft = CGMutablePath()
            shaft.move(to: start.cgPoint)
            shaft.addLine(to: geo.shaftEnd.cgPoint)
            strokePath(shaft, style: item.style, lineWidth: item.lineWidth, in: ctx)

            let head = CGMutablePath()
            head.move(to: geo.tip.cgPoint)
            head.addLine(to: geo.leftWing.cgPoint)
            head.addLine(to: geo.rightWing.cgPoint)
            head.closeSubpath()

            switch item.style {
            case .solid(let color):
                ctx.setFillColor(color.cgColor)
                ctx.addPath(head)
                ctx.fillPath()
            case .gradient(let grad):
                ctx.setFillColor(grad.end.cgColor)
                ctx.addPath(head)
                ctx.fillPath()
            }

        case .rectangle(let rect, let filled):
            let corner = min(6.0, min(rect.width, rect.height) * 0.12)
            let path = CGPath(
                roundedRect: rect.cgRect,
                cornerWidth: corner,
                cornerHeight: corner,
                transform: nil
            )
            if filled {
                ctx.saveGState()
                ctx.setFillColor(item.style.primaryColor.withAlpha(settings.shapeFillOpacity).cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.restoreGState()
            }
            strokePath(path, style: item.style, lineWidth: item.lineWidth, in: ctx)

        case .circle(let rect, let filled):
            let path = CGPath(ellipseIn: rect.cgRect, transform: nil)
            if filled {
                ctx.saveGState()
                ctx.setFillColor(item.style.primaryColor.withAlpha(settings.shapeFillOpacity).cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.restoreGState()
            }
            strokePath(path, style: item.style, lineWidth: item.lineWidth, in: ctx)

        case .mosaicStroke(let points, let pixelSize):
            let rawPath = GeometryEngine.smoothPath(for: points)
            let stroked = rawPath.copy(
                strokingWithWidth: CGFloat(max(8.0, item.lineWidth)),
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 4.0
            )
            renderMosaic(
                clipPath: stroked,
                boundingRect: stroked.boundingBoxOfPath,
                pixelSize: pixelSize,
                mosaicSourceImage: mosaicSourceImage,
                precomputedMosaicImages: precomputedMosaicImages,
                mosaicCache: mosaicCache,
                canvasBounds: canvasBounds,
                in: ctx
            )

        case .mosaicRect(let rect, let pixelSize):
            let cgRect = rect.cgRect
            guard cgRect.width >= 1 && cgRect.height >= 1 else { break }
            let corner = min(4.0, min(cgRect.width, cgRect.height) * 0.08)
            let path = CGPath(roundedRect: cgRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
            renderMosaic(
                clipPath: path,
                boundingRect: cgRect,
                pixelSize: pixelSize,
                mosaicSourceImage: mosaicSourceImage,
                precomputedMosaicImages: precomputedMosaicImages,
                mosaicCache: mosaicCache,
                canvasBounds: canvasBounds,
                in: ctx
            )

        case .text(let origin, let content, let fontSize):
            renderText(content, at: origin, fontSize: fontSize, color: item.style.primaryColor, in: ctx)
        }

        ctx.restoreGState()
    }

    private static func strokePath(
        _ path: CGPath,
        style: StrokeColorStyle,
        lineWidth: Double,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        ctx.setLineWidth(CGFloat(lineWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch style {
        case .solid(let color):
            ctx.setStrokeColor(color.cgColor)
            ctx.addPath(path)
            ctx.strokePath()

        case .gradient(let palette):
            let stroked = path.copy(
                strokingWithWidth: CGFloat(lineWidth),
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 4.0
            )
            let box = stroked.boundingBoxOfPath
            ctx.addPath(stroked)
            ctx.clip()
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let colors = [palette.start.cgColor, palette.end.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
                let startPt = CGPoint(x: box.minX, y: box.maxY)
                let endPt = CGPoint(x: box.maxX, y: box.minY)
                ctx.drawLinearGradient(gradient, start: startPt, end: endPt, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        }
        ctx.restoreGState()
    }

    private static func renderText(
        _ content: String,
        at origin: Point2D,
        fontSize: Double,
        color: RGBAColor,
        in ctx: CGContext
    ) {
        guard !content.isEmpty else { return }
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -1),
            blur: 3.5,
            color: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.45).cgColor
        )

        let font = GeometryEngine.systemSemiboldFont(ofSize: CGFloat(fontSize))
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        let lineHeight = fontSize * 1.28

        // CoreGraphics / AppKit non-flipped coordinates have y growing upward;
        // draw lines going downward from origin.y
        for (idx, lineSubstr) in lines.enumerated() {
            let lineStr = String(lineSubstr)
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: color.cgColor
            ]
            let attrStr = CFAttributedStringCreate(nil, lineStr as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            let yPos = origin.y - Double(idx) * lineHeight
            ctx.textPosition = CGPoint(x: origin.x, y: yPos)
            CTLineDraw(ctLine, ctx)
        }
        ctx.restoreGState()
    }

    // MARK: - Cursor Highlight, Spotlight, Ripples & Magnifier

    public static func renderCursorEffects(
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

        // 3. Click ripple animations
        if settings.cursorClickAnimationEnabled && (input.isCursorHighlightActive || input.isSpotlightActive) {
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

        // 4. Magnifier Zoom lens (top-most)
        if input.isZoomActive, let cursor = input.cursorPointInView {
            renderMagnifier(
                in: ctx,
                center: cursor,
                capturedCrop: magnifierImage,
                settings: settings
            )
        }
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

        // Draw dimmed background with even-odd cutout
        let fullPath = CGMutablePath()
        fullPath.addRect(bounds)
        let cutoutPath = spotlightPath(in: cutoutRect, shape: settings.spotlightShape)
        fullPath.addPath(cutoutPath)

        ctx.addPath(fullPath)
        ctx.setFillColor(dimColor)
        ctx.fillPath(using: .evenOdd)

        // Soft inner edge ring for feathering & polish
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

        // Subtle luminous rim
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

        // Fill
        ctx.setFillColor(settings.cursorColor.withAlpha(settings.cursorOpacity).cgColor)
        ctx.addPath(shapePath)
        ctx.fillPath()

        // Border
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

        // Drop shadow behind lens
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

        // Clipped magnified image
        ctx.saveGState()
        ctx.addPath(lensPath)
        ctx.clip()

        if let image = capturedCrop {
            ctx.interpolationQuality = .high
            ctx.draw(image, in: lensRect)
        } else {
            ctx.setFillColor(RGBAColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 0.92).cgColor)
            ctx.fill(lensRect)
            renderText(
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

        // Crisp double bezel border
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

        // Compact zoom-factor pill badge at bottom rim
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
        renderText(
            badgeText,
            at: Point2D(x: Double(badgeRect.minX) + 8, y: Double(badgeRect.minY) + 5.5),
            fontSize: 11.5,
            color: .presentifyWhite,
            in: ctx
        )
        ctx.restoreGState()
    }

    // MARK: - Region Screenshot Selection Overlay

    public static func renderRegionCaptureOverlay(
        in ctx: CGContext,
        bounds: CGRect,
        selectionRect: Rect2D?,
        scale: Double = 2.0,
        isAdjusting: Bool = false
    ) {
        ctx.saveGState()
        let dimColor = RGBAColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 0.44).cgColor

        if let sel = selectionRect, sel.width >= 2, sel.height >= 2 {
            let fullPath = CGMutablePath()
            fullPath.addRect(bounds)
            fullPath.addRect(sel.cgRect)
            ctx.addPath(fullPath)
            ctx.setFillColor(dimColor)
            ctx.fillPath(using: .evenOdd)

            // Crisp sky-blue selection frame matching the precision screenshot HUD style
            let borderBlue = RGBAColor(hex: 0x38B6FF, alpha: 0.96)
            ctx.setStrokeColor(RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.35).cgColor)
            ctx.setLineWidth(2.4)
            ctx.stroke(sel.cgRect.insetBy(dx: -0.5, dy: -0.5))

            ctx.setStrokeColor(borderBlue.cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(sel.cgRect)

            // 4 bold L-shaped corner brackets for effortless visual anchoring & resize grabbing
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

            // Subtle midpoint resize dots on all 4 edges when in adjusting phase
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

            // Live pixel size badge above top-left corner of selection (frosted sky-blue/dark glass pill)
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
            renderText(
                label,
                at: Point2D(x: Double(pillRect.minX) + 10, y: Double(pillRect.minY) + 6.5),
                fontSize: 12.5,
                color: .presentifyWhite,
                in: ctx
            )
        } else {
            ctx.setFillColor(dimColor)
            ctx.fill(bounds)

            // Centered top instruction pill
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
            renderText(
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
