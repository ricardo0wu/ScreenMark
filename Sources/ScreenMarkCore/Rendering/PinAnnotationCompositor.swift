import CoreGraphics
import Foundation

/// Composites vector annotations, mosaic, blur, numbered bubbles, and text onto a pinned
/// screenshot at the base image's exact native pixel resolution (preserving Retina sharpness
/// regardless of the pin's current zoom scale).
public enum PinAnnotationCompositor {
    public static func renderComposite(
        baseImage: CGImage,
        logicalSize: CGSize,
        items: [AnnotationItem],
        settings: AppSettings,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) -> CGImage? {
        let pxW = max(1, baseImage.width)
        let pxH = max(1, baseImage.height)
        let safeLogicalW = max(1.0, logicalSize.width)
        let safeLogicalH = max(1.0, logicalSize.height)

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let scaleX = CGFloat(pxW) / safeLogicalW
        let scaleY = CGFloat(pxH) / safeLogicalH
        ctx.scaleBy(x: scaleX, y: scaleY)

        let bounds = CGRect(origin: .zero, size: CGSize(width: safeLogicalW, height: safeLogicalH))
        ctx.interpolationQuality = .high
        ctx.draw(baseImage, in: bounds)

        if !items.isEmpty {
            let mosaicCache = MosaicPixelCache()
            mosaicCache.setSource(baseImage)
            AnnotationRenderer.renderAnnotations(
                in: ctx,
                items: items,
                draftItem: nil,
                selectionRect: nil,
                settings: settings,
                now: now,
                mosaicSourceImage: baseImage,
                mosaicCache: mosaicCache,
                canvasBounds: bounds
            )
        }

        return ctx.makeImage()
    }
}

/// Pure layout calculator for positioning the floating pin re-annotation toolbar
/// directly below (or above / inside) a pinned screenshot card without escaping visible screens.
public enum PinAnnotationToolbarLayout {
    public static func resolveFrame(
        pinFrame: Rect2D,
        toolbarSize: CGSize,
        visibleFrames: [Rect2D],
        gap: Double = 10.0,
        margin: Double = 8.0
    ) -> Rect2D {
        let width = max(1.0, Double(toolbarSize.width))
        let height = max(1.0, Double(toolbarSize.height))

        let screenRect = bestScreenFrame(for: pinFrame, in: visibleFrames)
        let idealX = pinFrame.midX - width / 2.0

        guard let screen = screenRect else {
            return Rect2D(x: round(idealX), y: round(pinFrame.minY - height - gap), width: ceil(width), height: ceil(height))
        }

        let minX = screen.minX + margin
        let maxX = max(minX, screen.maxX - width - margin)
        let x = min(max(idealX, minX), maxX)

        let belowY = pinFrame.minY - height - gap
        let aboveY = pinFrame.maxY + gap
        let minY = screen.minY + margin
        let maxY = max(minY, screen.maxY - height - margin)

        let y: Double
        if belowY >= minY {
            y = min(belowY, maxY)
        } else if aboveY + height <= screen.maxY - margin {
            y = max(aboveY, minY)
        } else {
            y = minY
        }

        return Rect2D(x: round(x), y: round(y), width: ceil(width), height: ceil(height))
    }

    private static func bestScreenFrame(for pinFrame: Rect2D, in visibleFrames: [Rect2D]) -> Rect2D? {
        guard !visibleFrames.isEmpty else { return nil }
        let center = Point2D(x: pinFrame.midX, y: pinFrame.midY)
        if let containing = visibleFrames.first(where: { $0.contains(center) }) {
            return containing
        }
        var best = visibleFrames[0]
        var bestArea = overlapArea(pinFrame, best)
        for candidate in visibleFrames.dropFirst() {
            let area = overlapArea(pinFrame, candidate)
            if area > bestArea {
                bestArea = area
                best = candidate
            }
        }
        return best
    }

    private static func overlapArea(_ a: Rect2D, _ b: Rect2D) -> Double {
        let w = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let h = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        guard w > 0 && h > 0 else { return 0 }
        return w * h
    }
}
