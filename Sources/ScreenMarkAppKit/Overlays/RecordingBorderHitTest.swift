import AppKit
import Foundation
import ScreenMarkCore

/// Geometry for the live recording border overlay and external drag handle (AppKit bottom-left coordinates).
public enum RecordingBorderHitTest {
    public static let borderStrokeWidth: CGFloat = 3
    public static let glowOutset: CGFloat = 10

    public static let dragHandleWidth: CGFloat = 88
    public static let dragHandleHeight: CGFloat = 22
    public static let dragHandleGap: CGFloat = 4
    /// Vertical span from crop top to handle bottom when placed above (`gap + height`).
    public static let dragHandleAboveSpan: CGFloat = dragHandleGap + dragHandleHeight

    /// Global frame for the external drag-handle panel, strictly disjoint from `cropRectScreen`.
    public static func dragHandleFrame(
        cropRectScreen: CGRect,
        screenVisibleFrame: CGRect,
        screenFrame: CGRect
    ) -> CGRect {
        let handleW = dragHandleWidth
        let handleH = dragHandleHeight
        var originY = cropRectScreen.maxY + dragHandleGap
        if cropRectScreen.maxY + dragHandleAboveSpan > screenVisibleFrame.maxY {
            originY = cropRectScreen.minY - dragHandleAboveSpan
        }
        var originX = cropRectScreen.midX - handleW * 0.5
        let minX = screenFrame.minX
        let maxX = screenFrame.maxX - handleW
        originX = min(max(originX, minX), maxX)
        let frame = CGRect(x: originX, y: originY, width: handleW, height: handleH)
        assert(frame.intersection(cropRectScreen).isEmpty, "drag handle must not overlap crop rect")
        return frame
    }

    public static func dragHandleFrame(selectionRect: Rect2D, on screen: NSScreen) -> CGRect {
        let crop = CGRect(
            x: screen.frame.origin.x + selectionRect.x,
            y: screen.frame.origin.y + selectionRect.y,
            width: selectionRect.width,
            height: selectionRect.height
        )
        return dragHandleFrame(
            cropRectScreen: crop,
            screenVisibleFrame: screen.visibleFrame,
            screenFrame: screen.frame
        )
    }

    /// Whether a mouse-down should dismiss the recording completion panel (click outside the panel).
    public static func shouldDismissCompletionPanel(eventWindow: NSWindow?, completionPanel: NSWindow) -> Bool {
        guard let eventWindow else { return true }
        return eventWindow !== completionPanel
    }
}