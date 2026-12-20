import CoreGraphics
import CoreImage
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
        guard let generated = AnnotationRenderer.makePixelatedImage(from: source, blockSizePx: cellPt * backingScale) else {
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

public enum AnnotationRenderer {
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
        hoveredHandle: TransformHandle? = nil,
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
                ctx.setFillColor(RGBAColor(hex: 0x0A84FF, alpha: isSelected ? 0.10 : 0.07).cgColor)
                let path = CGPath(roundedRect: box.cgRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(RGBAColor(hex: 0x0A84FF, alpha: isSelected ? 0.92 : 0.70).cgColor)
                ctx.setLineWidth(isSelected ? 1.6 : 1.35)
                if !isSelected {
                    ctx.setLineDash(phase: 0, lengths: [5, 3])
                }
                ctx.addPath(path)
                ctx.strokePath()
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

            // Draw interactive transform handles + top-right delete (`×`) badge above the artwork when selected
            if item.id == selectedItemID {
                renderTransformHandles(for: item, hoveredHandle: hoveredHandle, in: ctx)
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

    private static func renderTransformHandles(
        for item: AnnotationItem,
        hoveredHandle: TransformHandle?,
        in ctx: CGContext
    ) {
        let handles = GeometryEngine.visibleTransformHandles(for: item)
        guard !handles.isEmpty else { return }

        ctx.saveGState()
        for pos in handles {
            let isHovered = (hoveredHandle == pos.handle)
            let size: CGFloat = isHovered ? 10.5 : 8.5
            let hr = CGRect(
                x: CGFloat(pos.point.x) - size / 2.0,
                y: CGFloat(pos.point.y) - size / 2.0,
                width: size,
                height: size
            )
            ctx.setFillColor(isHovered ? RGBAColor(hex: 0x0A84FF).cgColor : RGBAColor.presentifyWhite.cgColor)
            ctx.setStrokeColor(isHovered ? RGBAColor.presentifyWhite.cgColor : RGBAColor(hex: 0x0A84FF).cgColor)
            ctx.setLineWidth(1.75)
            ctx.fillEllipse(in: hr)
            ctx.strokeEllipse(in: hr)
        }
        ctx.restoreGState()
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

        case .blurRect(let rect, let radius):
            let cgRect = rect.cgRect
            guard cgRect.width >= 1 && cgRect.height >= 1 else { break }
            let path = CGPath(roundedRect: cgRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
            renderGaussianBlur(
                clipPath: path,
                rect: cgRect,
                radius: radius,
                sourceImage: mosaicSourceImage,
                canvasBounds: canvasBounds,
                in: ctx
            )

        case .numberedBubble(let origin, let number):
            renderNumberedBubble(at: origin, number: number, style: item.style, lineWidth: item.lineWidth, in: ctx)

        case .text(let origin, let content, let fontSize):
            renderText(content, at: origin, fontSize: fontSize, color: item.style.primaryColor, in: ctx)
        }

        ctx.restoreGState()
    }

    private static func renderGaussianBlur(
        clipPath: CGPath,
        rect: CGRect,
        radius: Double,
        sourceImage: CGImage?,
        canvasBounds: CGRect,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()
        guard let source = sourceImage, canvasBounds.width > 0, canvasBounds.height > 0 else {
            ctx.setFillColor(RGBAColor(red: 0.5, green: 0.5, blue: 0.52, alpha: 0.65).cgColor)
            ctx.fill(rect)
            ctx.restoreGState()
            return
        }
        let backingScale = CGFloat(source.width) / canvasBounds.width
        let crop = GeometryEngine.pixelCropRect(
            forAppKitRect: Rect2D(rect),
            inScreenSize: canvasBounds.size,
            scale: Double(backingScale)
        ).intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard crop.width >= 1, crop.height >= 1,
              let cropped = source.cropping(to: crop) else {
            ctx.restoreGState()
            return
        }
        let ciImage = CIImage(cgImage: cropped)
        let blurred = ciImage
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: CGFloat(radius) * backingScale * 0.35])
            .cropped(to: ciImage.extent)
        let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
        guard let out = ciCtx.createCGImage(blurred, from: ciImage.extent) else {
            ctx.restoreGState()
            return
        }
        ctx.interpolationQuality = .medium
        ctx.draw(out, in: rect)
        ctx.restoreGState()
    }

    private static func renderNumberedBubble(
        at origin: Point2D,
        number: Int,
        style: StrokeColorStyle,
        lineWidth: Double,
        in ctx: CGContext
    ) {
        let diameter = max(28.0, lineWidth * 5.6)
        let center = origin.cgPoint
        let badgeRect = CGRect(
            x: center.x - diameter / 2,
            y: center.y - diameter / 2,
            width: diameter,
            height: diameter
        )
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 4, color: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.28).cgColor)
        ctx.setFillColor(style.primaryColor.cgColor)
        ctx.fillEllipse(in: badgeRect)
        ctx.setStrokeColor(RGBAColor.presentifyWhite.cgColor)
        ctx.setLineWidth(2.0)
        ctx.strokeEllipse(in: badgeRect.insetBy(dx: 1, dy: 1))
        let label = NumberedBubbleCounter.displayLabel(for: number)
        let fontSize = diameter * 0.46
        let font = GeometryEngine.systemSemiboldFont(ofSize: fontSize)
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: RGBAColor.presentifyWhite.cgColor]
        let attrStr = CFAttributedStringCreate(nil, label as CFString, attrs as CFDictionary)!
        let ctLine = CTLineCreateWithAttributedString(attrStr)
        let w = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
        let textOrigin = CGPoint(x: badgeRect.midX - w / 2, y: badgeRect.midY - fontSize * 0.36)
        ctx.textPosition = textOrigin
        CTLineDraw(ctLine, ctx)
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

    internal static func renderText(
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
}
