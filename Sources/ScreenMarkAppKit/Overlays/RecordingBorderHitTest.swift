import AppKit
import Foundation
import ScreenMarkCore

/// Testable hit targets for the live recording border overlay (AppKit bottom-left coordinates).
public enum RecordingBorderHitTest {
    public static let borderStrokeWidth: CGFloat = 3
    public static let glowOutset: CGFloat = 10
    public static let handleWidth: CGFloat = 44
    public static let handleHeight: CGFloat = 14

    /// Returns whether the point is draggable (`true`), pass-through interior (`false`), or outside the overlay (`nil`).
    public static func hitTest(point: NSPoint, selectionRect: Rect2D) -> Bool? {
        let inner = CGRect(
            x: selectionRect.x,
            y: selectionRect.y,
            width: selectionRect.width,
            height: selectionRect.height
        )
        if inner.contains(point) {
            if handleRect(for: inner).contains(point) { return true }
            return false
        }
        let outer = inner.insetBy(dx: -glowOutset, dy: -glowOutset)
        if outer.contains(point) {
            return true
        }
        return nil
    }

    public static func handleRect(for inner: CGRect) -> CGRect {
        CGRect(
            x: inner.midX - handleWidth * 0.5,
            y: inner.maxY + 2,
            width: handleWidth,
            height: handleHeight
        )
    }
}