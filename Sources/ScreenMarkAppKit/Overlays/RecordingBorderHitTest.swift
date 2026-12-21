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

// MARK: - Live HUD border drag (global screen anchor, integer origins)

public enum RecordingHUDDragTracking {
    public static func cropRectScreen(selectionRect: Rect2D, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.origin.x + selectionRect.x,
            y: screenFrame.origin.y + selectionRect.y,
            width: selectionRect.width,
            height: selectionRect.height
        )
    }

    /// Computes crop rect from an immutable drag-start anchor and current global mouse position (no window-local feedback).
    public static func cropRectDuringDrag(
        dragStartMouseScreen: NSPoint,
        dragStartCropRect: Rect2D,
        currentMouseScreen: NSPoint,
        displaySize: CGSize
    ) -> Rect2D {
        let dx = Double(currentMouseScreen.x - dragStartMouseScreen.x)
        let dy = Double(currentMouseScreen.y - dragStartMouseScreen.y)
        let moved = RecordingGeometry.clampedMovedRect(
            original: dragStartCropRect,
            deltaX: dx,
            deltaY: dy,
            displaySize: displaySize
        )
        return Rect2D(
            x: moved.x.rounded(),
            y: moved.y.rounded(),
            width: moved.width,
            height: moved.height
        )
    }

    /// Keeps drag handle at the same offset from crop origin while the border moves (no above/below flip mid-drag).
    public static func dragHandleFrameWithLockedOffset(
        cropRectScreen: CGRect,
        lockedOffsetFromCropOrigin: CGPoint,
        handleSize: CGSize,
        screenFrame: CGRect
    ) -> CGRect {
        var origin = CGPoint(
            x: cropRectScreen.origin.x + lockedOffsetFromCropOrigin.x,
            y: cropRectScreen.origin.y + lockedOffsetFromCropOrigin.y
        )
        let minX = screenFrame.minX
        let maxX = screenFrame.maxX - handleSize.width
        origin.x = min(max(origin.x, minX), maxX)
        return CGRect(origin: origin, size: handleSize)
    }
}

// MARK: - Joint HUD layout (drag handle + control capsule, never overlap)

public enum RecordingHUDLayout {
    public static let dragAboveGap: CGFloat = 6
    public static let controlBelowGap: CGFloat = 10
    public static let sideBySideGap: CGFloat = 12
    public static let minElementGap: CGFloat = 10
    public static let fallbackTopInset: CGFloat = 8

    public static func resolveFrames(
        cropRectScreen: CGRect,
        dragHandleSize: CGSize,
        controlSize: CGSize,
        visibleFrame: CGRect
    ) -> (dragHandleFrame: CGRect, controlFrame: CGRect) {
        let defaultPair = defaultVerticalStack(
            cropRectScreen: cropRectScreen,
            dragHandleSize: dragHandleSize,
            controlSize: controlSize,
            visibleFrame: visibleFrame
        )
        if isValidPlacement(
            drag: defaultPair.drag,
            control: defaultPair.control,
            cropRectScreen: cropRectScreen,
            visibleFrame: visibleFrame
        ) {
            return (defaultPair.drag, defaultPair.control)
        }

        let above = sideBySide(
            cropRectScreen: cropRectScreen,
            dragHandleSize: dragHandleSize,
            controlSize: controlSize,
            visibleFrame: visibleFrame,
            baseY: cropRectScreen.maxY + dragAboveGap,
            placeAboveCrop: true
        )
        if isValidPlacement(
            drag: above.drag,
            control: above.control,
            cropRectScreen: cropRectScreen,
            visibleFrame: visibleFrame
        ) {
            return (above.drag, above.control)
        }

        let below = sideBySide(
            cropRectScreen: cropRectScreen,
            dragHandleSize: dragHandleSize,
            controlSize: controlSize,
            visibleFrame: visibleFrame,
            baseY: cropRectScreen.minY - max(dragHandleSize.height, controlSize.height) - dragAboveGap,
            placeAboveCrop: false
        )
        if isValidPlacement(
            drag: below.drag,
            control: below.control,
            cropRectScreen: cropRectScreen,
            visibleFrame: visibleFrame
        ) {
            return (below.drag, below.control)
        }

        let rowH = max(dragHandleSize.height, controlSize.height)
        let fallbackY = visibleFrame.maxY - rowH - fallbackTopInset
        let fallback = sideBySide(
            cropRectScreen: cropRectScreen,
            dragHandleSize: dragHandleSize,
            controlSize: controlSize,
            visibleFrame: visibleFrame,
            baseY: fallbackY,
            placeAboveCrop: true,
            clampRowY: false
        )
        return (fallback.drag, fallback.control)
    }

    private static func defaultVerticalStack(
        cropRectScreen: CGRect,
        dragHandleSize: CGSize,
        controlSize: CGSize,
        visibleFrame: CGRect
    ) -> (drag: CGRect, control: CGRect) {
        let dragX = cropRectScreen.midX - dragHandleSize.width * 0.5
        let dragY = cropRectScreen.maxY + dragAboveGap
        let drag = clampHorizontally(
            CGRect(x: dragX, y: dragY, width: dragHandleSize.width, height: dragHandleSize.height),
            visibleFrame: visibleFrame
        )
        let controlX = cropRectScreen.midX - controlSize.width * 0.5
        let controlY = cropRectScreen.minY - controlSize.height - controlBelowGap
        let control = clampHorizontally(
            CGRect(x: controlX, y: controlY, width: controlSize.width, height: controlSize.height),
            visibleFrame: visibleFrame
        )
        return (drag, control)
    }

    private static func sideBySide(
        cropRectScreen: CGRect,
        dragHandleSize: CGSize,
        controlSize: CGSize,
        visibleFrame: CGRect,
        baseY: CGFloat,
        placeAboveCrop: Bool,
        clampRowY: Bool = true
    ) -> (drag: CGRect, control: CGRect) {
        let gap = sideBySideGap
        let rowW = dragHandleSize.width + gap + controlSize.width
        var startX = cropRectScreen.midX - rowW * 0.5
        startX = min(max(startX, visibleFrame.minX), visibleFrame.maxX - rowW)

        var dragY: CGFloat
        var controlY: CGFloat
        if placeAboveCrop {
            dragY = baseY
            controlY = baseY + (dragHandleSize.height - controlSize.height) * 0.5
        } else {
            let rowH = max(dragHandleSize.height, controlSize.height)
            let rowBottom = cropRectScreen.minY - dragAboveGap
            dragY = rowBottom - dragHandleSize.height
            controlY = rowBottom - controlSize.height
            if abs(dragHandleSize.height - controlSize.height) > 0.5 {
                dragY = rowBottom - rowH + (rowH - dragHandleSize.height) * 0.5
                controlY = rowBottom - rowH + (rowH - controlSize.height) * 0.5
            }
        }

        if clampRowY {
            let rowH = max(dragHandleSize.height, controlSize.height)
            let minY = visibleFrame.minY
            let maxY = visibleFrame.maxY - rowH
            if !placeAboveCrop {
                dragY = min(max(dragY, minY), maxY)
                controlY = min(max(controlY, minY), maxY)
            } else {
                let adjusted = min(max(baseY, minY), maxY)
                dragY = adjusted
                controlY = adjusted + (dragHandleSize.height - controlSize.height) * 0.5
            }
        }

        let drag = CGRect(x: startX, y: dragY, width: dragHandleSize.width, height: dragHandleSize.height)
        let control = CGRect(
            x: startX + dragHandleSize.width + gap,
            y: controlY,
            width: controlSize.width,
            height: controlSize.height
        )
        return (drag, control)
    }

    private static func clampHorizontally(_ frame: CGRect, visibleFrame: CGRect) -> CGRect {
        var f = frame
        let minX = visibleFrame.minX
        let maxX = visibleFrame.maxX - f.width
        f.origin.x = min(max(f.origin.x, minX), maxX)
        return f
    }

    public static func isContained(_ frame: CGRect, in visibleFrame: CGRect) -> Bool {
        visibleFrame.minX <= frame.minX
            && visibleFrame.maxX >= frame.maxX
            && visibleFrame.minY <= frame.minY
            && visibleFrame.maxY >= frame.maxY
    }

    public static func minimumGap(between a: CGRect, and b: CGRect) -> CGFloat {
        if a.intersects(b) { return -1 }
        let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX))
        let dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
        if dx == 0 { return dy }
        if dy == 0 { return dx }
        return hypot(dx, dy)
    }

    private static func isValidPlacement(
        drag: CGRect,
        control: CGRect,
        cropRectScreen: CGRect,
        visibleFrame: CGRect
    ) -> Bool {
        guard isContained(drag, in: visibleFrame), isContained(control, in: visibleFrame) else { return false }
        guard drag.intersection(cropRectScreen).isEmpty, control.intersection(cropRectScreen).isEmpty else { return false }
        guard minimumGap(between: drag, and: control) >= minElementGap else { return false }
        return true
    }
}