import CoreGraphics
import CoreText
import Foundation

public enum GeometryEngine {
    /// Creates a CoreText system UI semibold font matching `NSFont.systemFont(ofSize:weight:.semibold)`
    /// so inline text editing and committed CoreText canvas rendering share identical metrics and glyph fallback.
    public static func systemSemiboldFont(ofSize size: CGFloat) -> CTFont {
        let baseFont = CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue-Medium" as CFString, size, nil)
        let traits: [CFString: Any] = [
            kCTFontWeightTrait: CGFloat(0.3) // NSFont.Weight.semibold.rawValue
        ]
        let attributes: [CFString: Any] = [
            kCTFontTraitsAttribute: traits
        ]
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(
            CTFontCopyFontDescriptor(baseFont),
            attributes as CFDictionary
        )
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    /// Clamps a window rect into the best matching visible screen frame (largest intersection,
    /// or nearest center when the previous monitor was disconnected), ensuring the panel never goes offscreen.
    public static func clampRect(
        _ rect: Rect2D,
        intoVisibleFrames visibleFrames: [Rect2D],
        margin: Double = 8.0
    ) -> Rect2D {
        guard !visibleFrames.isEmpty else { return rect }

        let targetFrame: Rect2D = {
            var bestOverlapFrame: Rect2D?
            var bestOverlapArea: Double = 0
            for frame in visibleFrames {
                let ix = max(rect.minX, frame.minX)
                let iy = max(rect.minY, frame.minY)
                let ax = min(rect.maxX, frame.maxX)
                let ay = min(rect.maxY, frame.maxY)
                if ax > ix && ay > iy {
                    let area = (ax - ix) * (ay - iy)
                    if area > bestOverlapArea {
                        bestOverlapArea = area
                        bestOverlapFrame = frame
                    }
                }
            }
            if let overlap = bestOverlapFrame {
                return overlap
            }
            let rectCenter = Point2D(x: rect.midX, y: rect.midY)
            return visibleFrames.min { lhs, rhs in
                rectCenter.distance(to: Point2D(x: lhs.midX, y: lhs.midY))
                    < rectCenter.distance(to: Point2D(x: rhs.midX, y: rhs.midY))
            } ?? visibleFrames[0]
        }()

        let minX = targetFrame.minX + margin
        let maxX = max(minX, targetFrame.maxX - rect.width - margin)
        let minY = targetFrame.minY + margin
        let maxY = max(minY, targetFrame.maxY - rect.height - margin)

        let clampedX = min(max(rect.x, minX), maxX)
        let clampedY = min(max(rect.y, minY), maxY)
        return Rect2D(x: clampedX, y: clampedY, width: rect.width, height: rect.height)
    }

    /// Snaps an endpoint relative to start to the nearest 45-degree increment (0, 45, 90, 135, 180, ...).
    public static func snapLine(from start: Point2D, to end: Point2D) -> Point2D {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.0001 else { return end }
        let angle = atan2(dy, dx)
        let step = Double.pi / 4.0
        let snappedAngle = round(angle / step) * step
        return Point2D(
            x: start.x + cos(snappedAngle) * length,
            y: start.y + sin(snappedAngle) * length
        )
    }

    /// Constrains a bounding rectangle from anchor -> current to a 1:1 square (for Shift + Rectangle/Circle).
    public static func constrainedSquareRect(from start: Point2D, to end: Point2D) -> Rect2D {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let side = max(abs(dx), abs(dy))
        let signedEnd = Point2D(
            x: start.x + (dx >= 0 ? side : -side),
            y: start.y + (dy >= 0 ? side : -side)
        )
        return Rect2D(from: start, to: signedEnd)
    }

    /// Computes arrow head triangle vertices (tip, leftWing, rightWing) and shortened shaft end.
    public static func arrowGeometry(
        from start: Point2D,
        to end: Point2D,
        lineWidth: Double
    ) -> (shaftEnd: Point2D, tip: Point2D, leftWing: Point2D, rightWing: Point2D) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.001 else {
            return (end, end, end, end)
        }
        let ux = dx / length
        let uy = dy / length
        let headLength = min(max(lineWidth * 3.8, 10.0), length * 0.45)
        let headWidth = headLength * 0.72
        let baseCenter = Point2D(x: end.x - ux * headLength, y: end.y - uy * headLength)
        let perpX = -uy
        let perpY = ux
        let leftWing = Point2D(
            x: baseCenter.x + perpX * (headWidth / 2.0),
            y: baseCenter.y + perpY * (headWidth / 2.0)
        )
        let rightWing = Point2D(
            x: baseCenter.x - perpX * (headWidth / 2.0),
            y: baseCenter.y - perpY * (headWidth / 2.0)
        )
        let shaftEnd = Point2D(
            x: end.x - ux * (headLength * 0.72),
            y: end.y - uy * (headLength * 0.72)
        )
        return (shaftEnd, end, leftWing, rightWing)
    }

    /// Downsamples near-duplicate points and builds a smooth CGPath using midpoint quadratic curves.
    public static func simplifiedPoints(_ points: [Point2D], minDistance: Double = 1.5) -> [Point2D] {
        guard points.count > 2 else { return points }
        var result: [Point2D] = [points[0]]
        for idx in 1..<(points.count - 1) {
            if points[idx].distance(to: result[result.count - 1]) >= minDistance {
                result.append(points[idx])
            }
        }
        if let last = points.last, last.distance(to: result[result.count - 1]) > 0.01 {
            result.append(last)
        }
        return result
    }

    public static func smoothPath(for rawPoints: [Point2D]) -> CGPath {
        let path = CGMutablePath()
        let points = simplifiedPoints(rawPoints)
        guard let first = points.first else { return path }

        if points.count == 1 {
            path.move(to: first.cgPoint)
            path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5))
            return path
        }

        if points.count == 2 {
            path.move(to: first.cgPoint)
            path.addLine(to: points[1].cgPoint)
            return path
        }

        path.move(to: first.cgPoint)
        for idx in 1..<(points.count - 1) {
            let current = points[idx]
            let next = points[idx + 1]
            let midpoint = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            path.addQuadCurve(to: midpoint, control: current.cgPoint)
        }
        if let last = points.last {
            path.addLine(to: last.cgPoint)
        }
        return path
    }

    public static func distanceFromPoint(_ p: Point2D, toSegmentA a: Point2D, b: Point2D) -> Double {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        if lenSq < 0.00001 {
            return p.distance(to: a)
        }
        let t = max(0.0, min(1.0, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq))
        let proj = Point2D(x: a.x + t * abx, y: a.y + t * aby)
        return p.distance(to: proj)
    }

    /// Converts an AppKit view-local rect (bottom-left origin, points) into a CGImage pixel crop rect (top-left origin, pixels).
    public static func pixelCropRect(
        forAppKitRect rect: Rect2D,
        inScreenSize screenSize: CGSize,
        scale: Double
    ) -> CGRect {
        let clampedScale = max(1.0, scale)
        let imgW = Double(screenSize.width) * clampedScale
        let imgH = Double(screenSize.height) * clampedScale

        let xPx = rect.minX * clampedScale
        let topFromBottom = rect.maxY
        let yPx = (Double(screenSize.height) - topFromBottom) * clampedScale
        let wPx = rect.width * clampedScale
        let hPx = rect.height * clampedScale

        let raw = CGRect(x: xPx, y: yPx, width: wPx, height: hPx).integral
        let bounds = CGRect(x: 0, y: 0, width: imgW, height: imgH)
        return raw.intersection(bounds)
    }

    public static func boundingBox(of item: AnnotationItem) -> Rect2D {
        let pad = max(item.lineWidth * 0.6, 6.0)
        switch item.geometry {
        case .freehand(let pts), .highlighter(let pts), .mosaicStroke(let pts, _):
            guard let first = pts.first else { return Rect2D(x: 0, y: 0, width: 0, height: 0) }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in pts {
                minX = min(minX, p.x)
                maxX = max(maxX, p.x)
                minY = min(minY, p.y)
                maxY = max(maxY, p.y)
            }
            return Rect2D(x: minX, y: minY, width: maxX - minX, height: maxY - minY).expanded(by: pad)

        case .line(let start, let end), .arrow(let start, let end):
            return Rect2D(from: start, to: end).expanded(by: max(pad, 14.0))

        case .rectangle(let rect, _), .circle(let rect, _), .mosaicRect(let rect, _):
            return rect.expanded(by: pad)

        case .text(let origin, let content, let fontSize):
            let font = systemSemiboldFont(ofSize: CGFloat(fontSize))
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
            let lineHeight = fontSize * 1.28
            var maxWidth = fontSize * 1.2
            for lineSubstr in lines {
                let lineStr = String(lineSubstr)
                let attrs: [CFString: Any] = [kCTFontAttributeName: font]
                let attrStr = CFAttributedStringCreate(nil, lineStr as CFString, attrs as CFDictionary)!
                let ctLine = CTLineCreateWithAttributedString(attrStr)
                let w = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
                maxWidth = max(maxWidth, w)
            }
            let totalLines = max(1, lines.count)
            let descent = fontSize * 0.28
            let ascent = fontSize * 0.98
            let bottomY = origin.y - Double(totalLines - 1) * lineHeight - descent
            let topY = origin.y + ascent
            return Rect2D(
                x: origin.x - 6,
                y: bottomY - 4,
                width: maxWidth + 16,
                height: (topY - bottomY) + 8
            )
        }
    }

    /// Returns the 20x20pt circular delete (`×`) button rect centered at the top-right corner
    /// of the selected annotation's selection box (AppKit bottom-left coordinate system).
    public static func selectionDeleteButtonRect(for item: AnnotationItem) -> Rect2D {
        let box = boundingBox(of: item).expanded(by: 5)
        let size = 20.0
        return Rect2D(
            x: box.maxX - size / 2.0,
            y: box.maxY - size / 2.0,
            width: size,
            height: size
        )
    }

    public static func hitTest(item: AnnotationItem, at point: Point2D, tolerance: Double = 10.0) -> Bool {
        let threshold = max(tolerance, item.lineWidth * 0.75 + 6.0)
        switch item.geometry {
        case .freehand(let pts), .highlighter(let pts), .mosaicStroke(let pts, _):
            guard !pts.isEmpty else { return false }
            if pts.count == 1 {
                return point.distance(to: pts[0]) <= threshold
            }
            for idx in 0..<(pts.count - 1) {
                if distanceFromPoint(point, toSegmentA: pts[idx], b: pts[idx + 1]) <= threshold {
                    return true
                }
            }
            return false

        case .line(let start, let end), .arrow(let start, let end):
            return distanceFromPoint(point, toSegmentA: start, b: end) <= threshold

        case .rectangle(let rect, let filled):
            if filled {
                return rect.expanded(by: threshold * 0.5).contains(point)
            }
            let outer = rect.expanded(by: threshold)
            let inner = rect.insetBy(dx: threshold, dy: threshold)
            return outer.contains(point) && !(inner.width > 0 && inner.height > 0 && inner.contains(point))

        case .circle(let rect, let filled):
            let rx = max(1.0, rect.width / 2.0)
            let ry = max(1.0, rect.height / 2.0)
            let cx = rect.midX
            let cy = rect.midY
            let norm = pow((point.x - cx) / rx, 2) + pow((point.y - cy) / ry, 2)
            if filled {
                return norm <= 1.15
            }
            let outerRx = rx + threshold
            let outerRy = ry + threshold
            let innerRx = max(0.0, rx - threshold)
            let innerRy = max(0.0, ry - threshold)
            let insideOuter = pow((point.x - cx) / outerRx, 2) + pow((point.y - cy) / outerRy, 2) <= 1.0
            if innerRx <= 0 || innerRy <= 0 {
                return insideOuter
            }
            let insideInner = pow((point.x - cx) / innerRx, 2) + pow((point.y - cy) / innerRy, 2) < 1.0
            return insideOuter && !insideInner

        case .mosaicRect(let rect, _):
            return rect.expanded(by: 4.0).contains(point)

        case .text:
            return boundingBox(of: item).expanded(by: 6.0).contains(point)
        }
    }
}
