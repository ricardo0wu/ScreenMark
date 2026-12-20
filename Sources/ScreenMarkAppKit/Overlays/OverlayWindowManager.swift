import AppKit
import Foundation
import ScreenMarkCore

@MainActor
public final class OverlayWindowManager {
    private var annotationPanels: [CGDirectDisplayID: AnnotationOverlayPanel] = [:]
    private var cursorPanels: [CGDirectDisplayID: CursorEffectsOverlayPanel] = [:]
    private weak var canvasDelegate: AnnotationCanvasDelegate?

    public var onScreensChanged: (() -> Void)?

    public init(canvasDelegate: AnnotationCanvasDelegate, createPanels: Bool = true) {
        guard createPanels else { return }
        self.canvasDelegate = canvasDelegate
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        rebuildPanels()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleScreensChanged() {
        rebuildPanels()
        onScreensChanged?()
    }

    public func rebuildPanels() {
        for panel in annotationPanels.values { panel.orderOut(nil) }
        for panel in cursorPanels.values { panel.orderOut(nil) }
        annotationPanels.removeAll()
        cursorPanels.removeAll()

        guard let delegate = canvasDelegate else { return }
        for screen in NSScreen.screens {
            let id = screen.displayID
            annotationPanels[id] = AnnotationOverlayPanel(for: screen, delegate: delegate)
            cursorPanels[id] = CursorEffectsOverlayPanel(for: screen)
        }
    }

    public var overlayWindowNumbers: Set<Int> {
        var numbers: Set<Int> = []
        for panel in annotationPanels.values { numbers.insert(panel.windowNumber) }
        for panel in cursorPanels.values { numbers.insert(panel.windowNumber) }
        return numbers
    }

    public func screenContaining(globalPoint: Point2D) -> NSScreen? {
        let cgPt = globalPoint.cgPoint
        return NSScreen.screens.first(where: { $0.frame.contains(cgPt) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    public func updateAnnotationVisibility(state: PresentationCoordinatorState) {
        let plan = state.overlayVisibility
        let shouldShow = plan.showAnnotationCanvas
        let shouldCapture = plan.captureMouseForAnnotation

        for (id, panel) in annotationPanels {
            if let screen = NSScreen.screens.first(where: { $0.displayID == id }) {
                panel.setFrame(screen.frame, display: false)
            }
            panel.ignoresMouseEvents = !shouldCapture
            if shouldShow {
                if !panel.isVisible {
                    panel.orderFrontRegardless()
                }
                panel.canvasView.refresh()
            } else {
                panel.canvasView.commitActiveTextIfNeeded()
                panel.orderOut(nil)
            }
        }

        if shouldCapture {
            focusActiveAnnotationPanel()
        }
    }

    public func focusActiveAnnotationPanel(activate: Bool = false) {
        let activeScreen = screenContaining(globalPoint: Point2D(NSEvent.mouseLocation))
        if let id = activeScreen?.displayID, let panel = annotationPanels[id] {
            if activate { NSApp.activate(ignoringOtherApps: true) }
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(panel.canvasView)
        }
    }

    public func refreshAnnotationCanvases() {
        for panel in annotationPanels.values where panel.isVisible {
            panel.canvasView.applyToolCursor()
            panel.canvasView.refresh()
        }
    }

    public func syncActiveEditorsAndSelection(
        settings: AppSettings,
        colorStyle: StrokeColorStyle? = nil,
        updateSize: Bool,
        updateColor: Bool
    ) {
        let style: StrokeColorStyle = colorStyle ?? (settings.useRandomGradient
            ? .gradient(GradientPalette.random())
            : .solid(settings.activeSolidColor))
        for panel in annotationPanels.values where panel.isVisible {
            panel.canvasView.applyLiveStyleUpdate(
                settings: settings,
                colorStyle: style,
                updateSize: updateSize,
                updateColor: updateColor
            )
        }
    }

    public func commitAllActiveTextFields() {
        for panel in annotationPanels.values {
            panel.canvasView.commitActiveTextIfNeeded()
        }
    }

    public func setLiveMosaicSnapshots(_ snapshots: [CGDirectDisplayID: CGImage]) {
        for (id, panel) in annotationPanels {
            panel.canvasView.setLiveMosaicSourceImage(snapshots[id])
        }
    }

    public func clearLiveMosaicSnapshots() {
        for panel in annotationPanels.values {
            panel.canvasView.setLiveMosaicSourceImage(nil)
        }
    }

    public func updateCursorEffects(
        state: PresentationCoordinatorState,
        settings: AppSettings,
        globalCursor: Point2D,
        highlightAlpha: Double,
        ripples: [ClickRipple],
        magnifierImage: CGImage?,
        now: TimeInterval,
        forceRedraw: Bool = false
    ) {
        let anyActive = state.overlayVisibility.showCursorEffects
        for (id, panel) in cursorPanels {
            guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else {
                panel.effectsView.resetRenderCache()
                panel.orderOut(nil)
                continue
            }
            if !anyActive {
                panel.effectsView.resetRenderCache()
                panel.orderOut(nil)
                continue
            }

            let cursorInScreen: Point2D? = screen.frame.contains(globalCursor.cgPoint)
                ? Point2D(x: globalCursor.x - Double(screen.frame.origin.x), y: globalCursor.y - Double(screen.frame.origin.y))
                : nil

            let input = CursorEffectsRenderInput(
                cursorPointInView: cursorInScreen,
                isCursorHighlightActive: state.isCursorHighlightActive,
                cursorHighlightAlphaMultiplier: highlightAlpha,
                isSpotlightActive: state.isSpotlightActive,
                isZoomActive: state.isZoomActive,
                ripples: ripples,
                isLaserPointerActive: state.isLaserPointerActive,
                laserTrail: state.laserTrail.visiblePoints(at: now),
                keystrokeEntries: state.keystrokeVisualizer.visibleEntries(at: now),
                screenOriginInGlobal: Point2D(screen.frame.origin),
                now: now
            )

            let screenHasLocalRipples = settings.cursorClickAnimationEnabled
                && (state.isCursorHighlightActive || state.isSpotlightActive || state.isLaserPointerActive)
                && ripples.contains { ripple in
                    !ripple.isExpired(at: now) && screen.frame.insetBy(dx: -120, dy: -120).contains(ripple.screenLocation.cgPoint)
                }

            // Skip ordering front or redrawing inactive secondary displays
            let needsDisplayWork = state.isSpotlightActive || cursorInScreen != nil || screenHasLocalRipples
            if !needsDisplayWork && !panel.isVisible {
                continue
            }

            if !panel.isVisible {
                panel.setFrame(screen.frame, display: false)
                panel.orderFrontRegardless()
            }

            panel.effectsView.updateIfNeeded(
                input: input,
                settings: settings,
                magnifierImage: cursorInScreen != nil ? magnifierImage : nil,
                forceRedraw: forceRedraw
            )
        }
    }
}
