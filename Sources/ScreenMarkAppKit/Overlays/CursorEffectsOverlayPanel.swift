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

        self.level = OverlayWindowLevel.cursorEffects.windowLevel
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

    private var hasRenderedContent: Bool = false
    private var lastCursorPoint: Point2D?
    private var lastHighlightAlpha: Double = 0
    private var lastHadActiveRipples: Bool = false
    private var lastSpotlightActive: Bool = false
    private var lastCursorHighlightActive: Bool = false
    private var lastZoomActive: Bool = false
    private var lastMagnifierImageRef: CGImage?
    private var lastSettings: AppSettings?
    private var lastLocalizedBounds: CGRect = .null

    public override var isOpaque: Bool { false }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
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

    public func resetRenderCache() {
        hasRenderedContent = false
        lastCursorPoint = nil
        lastHighlightAlpha = 0
        lastHadActiveRipples = false
        lastSpotlightActive = false
        lastCursorHighlightActive = false
        lastZoomActive = false
        lastMagnifierImageRef = nil
        lastSettings = nil
        lastLocalizedBounds = .null
    }

    /// Updates cursor effects state and invalidates only when visual output actually changed,
    /// using dirty-rect invalidation whenever full-screen spotlight dimming is inactive.
    /// Returns `true` if a redraw was scheduled.
    @discardableResult
    public func updateIfNeeded(
        input: CursorEffectsRenderInput,
        settings: AppSettings,
        magnifierImage: CGImage?,
        forceRedraw: Bool = false
    ) -> Bool {
        let localRipples: [ClickRipple]
        if settings.cursorClickAnimationEnabled && (input.isCursorHighlightActive || input.isSpotlightActive) {
            let expandedBounds = bounds.insetBy(dx: -120, dy: -120)
            localRipples = input.ripples.filter { ripple in
                guard !ripple.isExpired(at: input.now) else { return false }
                let localPt = CGPoint(
                    x: ripple.screenLocation.x - input.screenOriginInGlobal.x,
                    y: ripple.screenLocation.y - input.screenOriginInGlobal.y
                )
                return expandedBounds.contains(localPt)
            }
        } else {
            localRipples = []
        }

        let hasActiveRipples = !localRipples.isEmpty
        let hasCursorHere = input.cursorPointInView != nil
        let hasVisibleHalo = hasCursorHere && input.isCursorHighlightActive && input.cursorHighlightAlphaMultiplier > 0.005
        let hasVisibleZoom = hasCursorHere && input.isZoomActive
        let hasContentNow = input.isSpotlightActive || hasVisibleHalo || hasActiveRipples || hasVisibleZoom

        // Secondary display with nothing active now and nothing previously drawn -> skip completely
        if !hasContentNow && !hasRenderedContent && !forceRedraw {
            return false
        }

        // Idle detection: skip redraw if nothing visual changed since last frame
        if !forceRedraw && !hasActiveRipples && !lastHadActiveRipples {
            let sameFlags =
                input.isSpotlightActive == lastSpotlightActive &&
                input.isCursorHighlightActive == lastCursorHighlightActive &&
                input.isZoomActive == lastZoomActive
            let sameCursor: Bool = {
                switch (input.cursorPointInView, lastCursorPoint) {
                case (nil, nil): return true
                case (let a?, let b?): return a.distance(to: b) < 0.05
                default: return false
                }
            }()
            let sameAlpha = abs(input.cursorHighlightAlphaMultiplier - lastHighlightAlpha) < 0.005
            let sameMagnifier = magnifierImage === lastMagnifierImageRef
            let sameSettings = lastSettings == settings

            if sameFlags && sameCursor && sameAlpha && sameMagnifier && sameSettings {
                return false
            }
        }

        var filteredInput = input
        filteredInput.ripples = localRipples

        self.renderInput = filteredInput
        self.settings = settings
        self.magnifierImage = magnifierImage

        let requiresFullScreenRedraw = input.isSpotlightActive || lastSpotlightActive || forceRedraw
        if requiresFullScreenRedraw {
            needsDisplay = true
            lastLocalizedBounds = input.isSpotlightActive ? bounds : currentLocalizedBounds(input: filteredInput, settings: settings)
        } else {
            let newBounds = currentLocalizedBounds(input: filteredInput, settings: settings)
            let dirty: CGRect
            if lastLocalizedBounds.isNull {
                dirty = newBounds
            } else if newBounds.isNull {
                dirty = lastLocalizedBounds
            } else {
                dirty = lastLocalizedBounds.union(newBounds)
            }
            let clampedDirty = dirty.intersection(bounds)
            if !clampedDirty.isNull && !clampedDirty.isEmpty {
                setNeedsDisplay(clampedDirty)
            }
            lastLocalizedBounds = newBounds
        }

        hasRenderedContent = hasContentNow
        lastCursorPoint = input.cursorPointInView
        lastHighlightAlpha = input.cursorHighlightAlphaMultiplier
        lastHadActiveRipples = hasActiveRipples
        lastSpotlightActive = input.isSpotlightActive
        lastCursorHighlightActive = input.isCursorHighlightActive
        lastZoomActive = input.isZoomActive
        lastMagnifierImageRef = magnifierImage
        lastSettings = settings
        return true
    }

    private func currentLocalizedBounds(
        input: CursorEffectsRenderInput,
        settings: AppSettings
    ) -> CGRect {
        var unionRect = CGRect.null

        if input.isCursorHighlightActive,
           let cursor = input.cursorPointInView,
           input.cursorHighlightAlphaMultiplier > 0.005 {
            let size = CGFloat(settings.cursorSize + settings.cursorBorderWidth * 2.0 + 16.0)
            let haloRect = CGRect(
                x: CGFloat(cursor.x) - size / 2.0,
                y: CGFloat(cursor.y) - size / 2.0,
                width: size,
                height: size
            )
            unionRect = unionRect.union(haloRect)
        }

        if settings.cursorClickAnimationEnabled && (input.isCursorHighlightActive || input.isSpotlightActive) {
            let maxRippleSize = CGFloat(settings.cursorSize * 1.85 + 24.0)
            for ripple in input.ripples {
                let lx = CGFloat(ripple.screenLocation.x - input.screenOriginInGlobal.x)
                let ly = CGFloat(ripple.screenLocation.y - input.screenOriginInGlobal.y)
                let rippleRect = CGRect(
                    x: lx - maxRippleSize / 2.0,
                    y: ly - maxRippleSize / 2.0,
                    width: maxRippleSize,
                    height: maxRippleSize
                )
                unionRect = unionRect.union(rippleRect)
            }
        }

        if input.isZoomActive, let cursor = input.cursorPointInView {
            // Generous margin for lens shadow (blur 20, y-offset -8) and bottom zoom badge pill
            let pad: CGFloat = 44.0
            let size = CGFloat(settings.zoomLensSize) + pad * 2.0
            let zoomRect = CGRect(
                x: CGFloat(cursor.x) - size / 2.0,
                y: CGFloat(cursor.y) - size / 2.0 - 14.0,
                width: size,
                height: size + 20.0
            )
            unionRect = unionRect.union(zoomRect)
        }

        return unionRect.isNull ? .null : unionRect.integral
    }
}
