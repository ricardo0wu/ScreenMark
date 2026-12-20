import AppKit
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenMarkCore

@MainActor
public enum ShareableWindowService {
    /// Fetches on-screen window bounds in AppKit screen-local coordinates for the given display.
    public static func windowFrames(on screen: NSScreen) async -> [Rect2D] {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return content.windows.compactMap { window -> Rect2D? in
                let frame = window.frame
                guard frame.intersects(screen.frame) else { return nil }
                guard frame.width >= 40, frame.height >= 40 else { return nil }
                let local = NSRect(
                    x: frame.origin.x - screen.frame.origin.x,
                    y: frame.origin.y - screen.frame.origin.y,
                    width: frame.width,
                    height: frame.height
                )
                return Rect2D(local)
            }
        } catch {
            return []
        }
    }
}