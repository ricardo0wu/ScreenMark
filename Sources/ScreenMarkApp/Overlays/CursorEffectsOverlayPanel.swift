import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore

@MainActor
public final class CursorEffectsOverlayPanel: NSPanel {
    public let effectsView: CursorEffectsCanvasView
    public let targetScreen: NSScreen

    public init(for screen: NSScreen) {
        self.targetScreen = screen
        self.effectsView = CursorEffectsCanvasView(frame: CGRect(origin: .zero, size: screen.frame.size))

        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = .screenSaver
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.isReleasedWhenClosed = false
        self.contentView = effectsView
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

@MainActor
public final class CursorEffectsCanvasView: NSView {
    public var renderInput: CursorEffectsRenderInput = CursorEffectsRenderInput(
        cursorPointInView: nil,
        isCursorHighlightActive: false,
        isSpotlightActive: false,
        isZoomActive: false
    )
    public var settings: AppSettings = AppSettings()
    public var magnifierImage: CGImage?

    public override var isOpaque: Bool { false }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        CanvasRenderer.renderCursorEffects(
            in: ctx,
            bounds: bounds,
            input: renderInput,
            settings: settings,
            magnifierImage: magnifierImage
        )
    }

    public func refresh() {
        needsDisplay = true
    }
}
