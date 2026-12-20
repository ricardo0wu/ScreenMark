/// A crop in display-local points. Its drag state is independent of the annotations
/// drawn inside the crop, including the Space gesture used while creating it.
public struct RegionSelectionSession: Sendable {
    public enum Handle: Sendable {
        case topLeft, topRight, bottomLeft, bottomRight, top, bottom, left, right
    }

    private enum Drag: Sendable {
        case creating(anchor: Point2D, previous: Point2D)
        case moving(start: Point2D, original: Rect2D)
        case resizing(handle: Handle, original: Rect2D)
    }

    public private(set) var rect: Rect2D?
    public private(set) var hoveredWindowRect: Rect2D?
    public private(set) var isAdjusting = false
    public var isDragging: Bool { drag != nil }
    public var isSpaceHeld = false
    private var drag: Drag?

    public init() {}

    public mutating func setHoveredWindow(_ window: Rect2D?) {
        hoveredWindowRect = window
    }

    public func handle(at point: Point2D) -> Handle? {
        guard let rect, isAdjusting else { return nil }
        let x = point.x, y = point.y
        let left = abs(x - rect.minX), right = abs(x - rect.maxX)
        let top = abs(y - rect.maxY), bottom = abs(y - rect.minY)
        let nearLeft = left < right, nearTop = top < bottom
        if point.distance(to: Point2D(x: nearLeft ? rect.minX : rect.maxX, y: nearTop ? rect.maxY : rect.minY)) <= 12 {
            if nearTop { return nearLeft ? .topLeft : .topRight }
            return nearLeft ? .bottomLeft : .bottomRight
        }
        guard rect.expanded(by: 9).contains(point) else { return nil }
        if min(left, right) <= 9 { return nearLeft ? .left : .right }
        if min(top, bottom) <= 9 { return nearTop ? .top : .bottom }
        return nil
    }

    public mutating func begin(at point: Point2D) {
        rect = Rect2D(from: point, to: point)
        drag = .creating(anchor: point, previous: point)
        isAdjusting = false
    }

    public mutating func beginMove(at point: Point2D) {
        guard let rect, isAdjusting else { return }
        drag = .moving(start: point, original: rect)
    }

    public mutating func beginResize(_ handle: Handle) {
        guard let rect, isAdjusting else { return }
        drag = .resizing(handle: handle, original: rect)
    }

    public mutating func update(to point: Point2D, in bounds: Rect2D) {
        guard let drag, let current = rect else { return }
        let point = Point2D(
            x: min(max(bounds.minX, point.x), bounds.maxX),
            y: min(max(bounds.minY, point.y), bounds.maxY)
        )
        switch drag {
        case .creating(var anchor, let previous):
            if isSpaceHeld {
                let moved = Self.move(current, dx: point.x - previous.x, dy: point.y - previous.y, in: bounds)
                anchor = Point2D(x: anchor.x + moved.x - current.x, y: anchor.y + moved.y - current.y)
                rect = moved
            } else {
                rect = WindowSnapEngine.rectFromDrag(
                    anchor: anchor,
                    current: point,
                    hoveredWindow: hoveredWindowRect
                )
            }
            self.drag = .creating(anchor: anchor, previous: point)
        case .moving(let start, let original):
            rect = Self.move(original, dx: point.x - start.x, dy: point.y - start.y, in: bounds)
        case .resizing(let handle, let original):
            var x1 = original.minX, x2 = original.maxX
            var y1 = original.minY, y2 = original.maxY
            switch handle {
            case .left: x1 = point.x
            case .right: x2 = point.x
            case .bottom: y1 = point.y
            case .top: y2 = point.y
            case .topLeft: x1 = point.x; y2 = point.y
            case .topRight: x2 = point.x; y2 = point.y
            case .bottomLeft: x1 = point.x; y1 = point.y
            case .bottomRight: x2 = point.x; y1 = point.y
            }
            var resized = Rect2D(x: min(x1, x2), y: min(y1, y2),
                                 width: max(12, abs(x2 - x1)), height: max(12, abs(y2 - y1)))
            if let window = hoveredWindowRect {
                resized = WindowSnapEngine.snapRect(resized, to: window)
            }
            rect = GeometryEngine.clampRect(resized, intoVisibleFrames: [bounds], margin: 0)
        }
    }

    public mutating func endDrag() {
        drag = nil
        isSpaceHeld = false
        if let rect, rect.width >= 8, rect.height >= 8 {
            isAdjusting = true
        } else {
            self = Self()
        }
    }

    public mutating func nudge(dx: Double, dy: Double, in bounds: Rect2D) {
        guard isAdjusting, let rect else { return }
        self.rect = Self.move(rect, dx: dx, dy: dy, in: bounds)
    }

    private static func move(_ rect: Rect2D, dx: Double, dy: Double, in bounds: Rect2D) -> Rect2D {
        let moved = Rect2D(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height)
        return GeometryEngine.clampRect(moved, intoVisibleFrames: [bounds], margin: 0)
    }
}
