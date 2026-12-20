import Foundation

/// Pure geometry helpers for snapping region selections to shareable window bounds.
public enum WindowSnapEngine {
    public static let defaultSnapThreshold: Double = 12.0

    /// Returns the window whose frame contains `point`, preferring the smallest area on overlap ties.
    public static func windowContaining(_ point: Point2D, in windows: [Rect2D]) -> Rect2D? {
        var best: Rect2D?
        var bestArea = Double.greatestFiniteMagnitude
        for frame in windows where frame.contains(point) {
            let area = frame.width * frame.height
            if area < bestArea {
                bestArea = area
                best = frame
            }
        }
        return best
    }

    /// Returns the window whose expanded frame is nearest to `point` when not inside any window.
    public static func nearestWindow(to point: Point2D, in windows: [Rect2D], maxDistance: Double = 48.0) -> Rect2D? {
        var best: Rect2D?
        var bestDist = maxDistance
        for frame in windows {
            let dist = distanceFromPoint(point, toRect: frame)
            if dist < bestDist {
                bestDist = dist
                best = frame
            }
        }
        return best
    }

    public static func hoveredWindow(at point: Point2D, in windows: [Rect2D]) -> Rect2D? {
        windowContaining(point, in: windows) ?? nearestWindow(to: point, in: windows)
    }

    /// Snaps each edge of `rect` to matching edges of `window` when within `threshold` points.
    public static func snapRect(_ rect: Rect2D, to window: Rect2D, threshold: Double = defaultSnapThreshold) -> Rect2D {
        var x1 = rect.minX, x2 = rect.maxX, y1 = rect.minY, y2 = rect.maxY

        if abs(x1 - window.minX) <= threshold { x1 = window.minX }
        if abs(x2 - window.maxX) <= threshold { x2 = window.maxX }
        if abs(y1 - window.minY) <= threshold { y1 = window.minY }
        if abs(y2 - window.maxY) <= threshold { y2 = window.maxY }

        if x2 - x1 < 8 { x2 = x1 + max(8, rect.width) }
        if y2 - y1 < 8 { y2 = y1 + max(8, rect.height) }

        return Rect2D(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
    }

    /// When creating a selection, optionally expand/snap to the hovered window if the drag is near its bounds.
    public static func rectFromDrag(
        anchor: Point2D,
        current: Point2D,
        hoveredWindow: Rect2D?,
        threshold: Double = defaultSnapThreshold
    ) -> Rect2D {
        var rect = Rect2D(from: anchor, to: current)
        guard let window = hoveredWindow, rect.width >= 8, rect.height >= 8 else { return rect }
        let edgesNearWindow =
            min(abs(rect.minX - window.minX), abs(rect.maxX - window.maxX),
                abs(rect.minY - window.minY), abs(rect.maxY - window.maxY)) <= threshold * 2
        if edgesNearWindow || window.intersects(rect) {
            rect = snapRect(rect, to: window, threshold: threshold)
        }
        return rect
    }

    private static func distanceFromPoint(_ point: Point2D, toRect rect: Rect2D) -> Double {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }
}