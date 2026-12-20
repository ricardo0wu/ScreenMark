import CoreGraphics
import Foundation

public struct Point2D: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ cgPoint: CGPoint) {
        self.x = Double(cgPoint.x)
        self.y = Double(cgPoint.y)
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }

    public func distance(to other: Point2D) -> Double {
        hypot(other.x - x, other.y - y)
    }
}

public struct Rect2D: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(from a: Point2D, to b: Point2D) {
        let minX = min(a.x, b.x)
        let minY = min(a.y, b.y)
        self.init(
            x: minX,
            y: minY,
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    public init(_ cgRect: CGRect) {
        self.init(
            x: Double(cgRect.origin.x),
            y: Double(cgRect.origin.y),
            width: Double(cgRect.size.width),
            height: Double(cgRect.size.height)
        )
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2.0 }
    public var midY: Double { y + height / 2.0 }

    public func insetBy(dx: Double, dy: Double) -> Rect2D {
        Rect2D(x: x + dx, y: y + dy, width: max(0, width - 2 * dx), height: max(0, height - 2 * dy))
    }

    public func expanded(by margin: Double) -> Rect2D {
        Rect2D(x: x - margin, y: y - margin, width: width + 2 * margin, height: height + 2 * margin)
    }

    public func contains(_ point: Point2D) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    public func intersects(_ other: Rect2D) -> Bool {
        !(maxX < other.minX || other.maxX < minX || maxY < other.minY || other.maxY < minY)
    }
}

public enum DrawingTool: String, Codable, CaseIterable, Identifiable, Sendable {
    case select
    case freehand
    case highlighter
    case line
    case arrow
    case rectangle
    case circle
    case mosaic
    case gaussianBlur
    case numberedBubble
    case text
    case eraser

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .select: return L10n.string("tool.select")
        case .freehand: return L10n.string("tool.freehand")
        case .highlighter: return L10n.string("tool.highlighter")
        case .line: return L10n.string("tool.line")
        case .arrow: return L10n.string("tool.arrow")
        case .rectangle: return L10n.string("tool.rectangle")
        case .circle: return L10n.string("tool.circle")
        case .mosaic: return L10n.string("tool.mosaic")
        case .gaussianBlur: return L10n.string("tool.gaussian_blur")
        case .numberedBubble: return L10n.string("tool.numbered_bubble")
        case .text: return L10n.string("tool.text")
        case .eraser: return L10n.string("tool.eraser")
        }
    }

    public var shortcutHint: String {
        switch self {
        case .select: return "V"
        case .freehand: return "F"
        case .highlighter: return "H"
        case .line: return "L"
        case .arrow: return "A"
        case .rectangle: return "R"
        case .circle: return "C"
        case .mosaic: return "M"
        case .gaussianBlur: return "B"
        case .numberedBubble: return "N"
        case .text: return "T"
        case .eraser: return "E"
        }
    }

    public var sfSymbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .freehand: return "scribble.variable"
        case .highlighter: return "highlighter"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .circle: return "circle"
        case .mosaic: return "squareshape.split.2x2"
        case .gaussianBlur: return "camera.filters"
        case .numberedBubble: return "1.circle"
        case .text: return "character.textbox"
        case .eraser: return "eraser"
        }
    }
}

public enum AnnotationGeometry: Codable, Equatable, Hashable, Sendable {
    case freehand([Point2D])
    case highlighter([Point2D])
    case line(start: Point2D, end: Point2D)
    case arrow(start: Point2D, end: Point2D)
    case rectangle(rect: Rect2D, filled: Bool)
    case circle(rect: Rect2D, filled: Bool)
    case mosaicStroke(points: [Point2D], pixelSize: Double)
    case mosaicRect(rect: Rect2D, pixelSize: Double)
    case blurRect(rect: Rect2D, radius: Double)
    case numberedBubble(origin: Point2D, number: Int)
    case text(origin: Point2D, content: String, fontSize: Double)

    public func translated(dx: Double, dy: Double) -> AnnotationGeometry {
        switch self {
        case .freehand(let pts):
            return .freehand(pts.map { Point2D(x: $0.x + dx, y: $0.y + dy) })
        case .highlighter(let pts):
            return .highlighter(pts.map { Point2D(x: $0.x + dx, y: $0.y + dy) })
        case .line(let start, let end):
            return .line(
                start: Point2D(x: start.x + dx, y: start.y + dy),
                end: Point2D(x: end.x + dx, y: end.y + dy)
            )
        case .arrow(let start, let end):
            return .arrow(
                start: Point2D(x: start.x + dx, y: start.y + dy),
                end: Point2D(x: end.x + dx, y: end.y + dy)
            )
        case .rectangle(let rect, let filled):
            return .rectangle(
                rect: Rect2D(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height),
                filled: filled
            )
        case .circle(let rect, let filled):
            return .circle(
                rect: Rect2D(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height),
                filled: filled
            )
        case .mosaicStroke(let pts, let pixelSize):
            return .mosaicStroke(
                points: pts.map { Point2D(x: $0.x + dx, y: $0.y + dy) },
                pixelSize: pixelSize
            )
        case .mosaicRect(let rect, let pixelSize):
            return .mosaicRect(
                rect: Rect2D(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height),
                pixelSize: pixelSize
            )
        case .blurRect(let rect, let radius):
            return .blurRect(
                rect: Rect2D(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height),
                radius: radius
            )
        case .numberedBubble(let origin, let number):
            return .numberedBubble(origin: Point2D(x: origin.x + dx, y: origin.y + dy), number: number)
        case .text(let origin, let content, let fontSize):
            return .text(
                origin: Point2D(x: origin.x + dx, y: origin.y + dy),
                content: content,
                fontSize: fontSize
            )
        }
    }
}

public struct AnnotationItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var geometry: AnnotationGeometry
    public var style: StrokeColorStyle
    public var lineWidth: Double
    public var opacity: Double
    public var isHighlighter: Bool
    public var createdAt: TimeInterval
    public var autoEraseDuration: TimeInterval?
    public var displayID: UInt32?

    private enum CodingKeys: String, CodingKey {
        case id
        case geometry
        case style
        case lineWidth
        case opacity
        case isHighlighter
        case createdAt
        case autoEraseDuration
        case displayID
    }

    public init(
        id: UUID = UUID(),
        geometry: AnnotationGeometry,
        style: StrokeColorStyle,
        lineWidth: Double,
        opacity: Double = 1.0,
        isHighlighter: Bool? = nil,
        createdAt: TimeInterval = Date().timeIntervalSinceReferenceDate,
        autoEraseDuration: TimeInterval? = nil,
        displayID: UInt32? = nil
    ) {
        self.id = id
        self.geometry = geometry
        self.style = style
        self.lineWidth = lineWidth
        self.opacity = opacity
        if let explicit = isHighlighter {
            self.isHighlighter = explicit
        } else if case .highlighter = geometry {
            self.isHighlighter = true
        } else {
            self.isHighlighter = false
        }
        self.createdAt = createdAt
        self.autoEraseDuration = autoEraseDuration
        self.displayID = displayID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.geometry = try container.decode(AnnotationGeometry.self, forKey: .geometry)
        self.style = try container.decode(StrokeColorStyle.self, forKey: .style)
        self.lineWidth = try container.decode(Double.self, forKey: .lineWidth)
        self.opacity = try container.decode(Double.self, forKey: .opacity)
        if let decoded = try container.decodeIfPresent(Bool.self, forKey: .isHighlighter) {
            self.isHighlighter = decoded
        } else {
            switch self.geometry {
            case .highlighter:
                self.isHighlighter = true
            case .line where self.opacity < 0.99:
                self.isHighlighter = true
            default:
                self.isHighlighter = false
            }
        }
        self.createdAt = try container.decode(TimeInterval.self, forKey: .createdAt)
        self.autoEraseDuration = try container.decodeIfPresent(TimeInterval.self, forKey: .autoEraseDuration)
        self.displayID = try container.decodeIfPresent(UInt32.self, forKey: .displayID)
    }

    public func effectiveAlpha(at now: TimeInterval, fadeWindow: TimeInterval = 0.65) -> Double {
        guard let duration = autoEraseDuration, duration > 0 else {
            return opacity
        }
        let elapsed = now - createdAt
        if elapsed >= duration {
            return 0.0
        }
        let fadeStart = max(0, duration - min(fadeWindow, duration * 0.45))
        if elapsed <= fadeStart {
            return opacity
        }
        let remainingRatio = max(0.0, (duration - elapsed) / max(0.001, duration - fadeStart))
        return opacity * remainingRatio
    }

    public func isExpired(at now: TimeInterval) -> Bool {
        guard let duration = autoEraseDuration, duration > 0 else { return false }
        return (now - createdAt) >= duration
    }
}
