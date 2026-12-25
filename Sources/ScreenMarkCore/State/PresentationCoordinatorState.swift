import Foundation

public struct ClickRipple: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var screenLocation: Point2D
    public var createdAt: TimeInterval
    public var duration: TimeInterval

    public init(
        id: UUID = UUID(),
        screenLocation: Point2D,
        createdAt: TimeInterval,
        duration: TimeInterval = 0.48
    ) {
        self.id = id
        self.screenLocation = screenLocation
        self.createdAt = createdAt
        self.duration = duration
    }

    public func progress(at now: TimeInterval) -> Double {
        guard duration > 0 else { return 1.0 }
        return min(max((now - createdAt) / duration, 0.0), 1.0)
    }

    public func isExpired(at now: TimeInterval) -> Bool {
        (now - createdAt) >= duration
    }
}

public struct SuspendedCaptureContext: Equatable, Sendable {
    public var wasAnnotating: Bool
    public var wasToolbarVisible: Bool
    public var wasShortcutsVisible: Bool
    public var wasWhiteboardActive: Bool

    public init(
        wasAnnotating: Bool,
        wasToolbarVisible: Bool,
        wasShortcutsVisible: Bool,
        wasWhiteboardActive: Bool
    ) {
        self.wasAnnotating = wasAnnotating
        self.wasToolbarVisible = wasToolbarVisible
        self.wasShortcutsVisible = wasShortcutsVisible
        self.wasWhiteboardActive = wasWhiteboardActive
    }
}

public enum OverlaySessionPhase: Equatable, Sendable {
    case idle
    case annotating
    case regionCapturing(SuspendedCaptureContext)
    case regionRecordingSelecting(SuspendedCaptureContext)
    case regionRecording(SuspendedCaptureContext)
}

public struct OverlayVisibilityPlan: Equatable, Sendable {
    public var showAnnotationCanvas: Bool
    public var captureMouseForAnnotation: Bool
    public var showFloatingToolbar: Bool
    public var showShortcutsCheatsheet: Bool
    public var showCursorEffects: Bool
    public var interceptGlobalEscape: Bool

    public init(
        showAnnotationCanvas: Bool,
        captureMouseForAnnotation: Bool,
        showFloatingToolbar: Bool,
        showShortcutsCheatsheet: Bool,
        showCursorEffects: Bool,
        interceptGlobalEscape: Bool
    ) {
        self.showAnnotationCanvas = showAnnotationCanvas
        self.captureMouseForAnnotation = captureMouseForAnnotation
        self.showFloatingToolbar = showFloatingToolbar
        self.showShortcutsCheatsheet = showShortcutsCheatsheet
        self.showCursorEffects = showCursorEffects
        self.interceptGlobalEscape = interceptGlobalEscape
    }
}

public struct PresentationCoordinatorState: Equatable, Sendable {
    public var isAnnotating: Bool = false
    public var showFloatingToolbar: Bool = true
    public var isWhiteboardActive: Bool = false
    public var isInteractivePassThrough: Bool = false
    public var isTemporaryPassThroughHeld: Bool = false
    public var isShortcutsCheatsheetVisible: Bool = false
    public var phase: OverlaySessionPhase = .idle
    public var isTransientlyHiddenForFullCapture: Bool = false

    public var isCursorHighlightActive: Bool = false
    public var isSpotlightActive: Bool = false
    public var isZoomActive: Bool = false
    public var isLaserPointerActive: Bool = false

    public var activeTool: DrawingTool = .freehand
    public var lastGradient: GradientPalette? = nil

    public var screenDocument = AnnotationDocument()
    public var whiteboardPages = WhiteboardPageStack()
    public var laserTrail = LaserTrailState()
    public var keystrokeVisualizer = KeystrokeVisualizerState()

    public var whiteboardDocument: AnnotationDocument {
        get { whiteboardPages.currentDocument }
        set { whiteboardPages.currentDocument = newValue }
    }

    public init() {}

    public var isRegionCaptureActive: Bool {
        if case .regionCapturing = phase { return true }
        return false
    }

    public var isRegionRecordingSelectionActive: Bool {
        if case .regionRecordingSelecting = phase { return true }
        return false
    }

    public var isRegionRecordingActive: Bool {
        if case .regionRecording = phase { return true }
        return false
    }

    public var isAnyRegionRecordingFlowActive: Bool {
        isRegionRecordingSelectionActive || isRegionRecordingActive
    }

    public var suspendedCaptureContext: SuspendedCaptureContext? {
        switch phase {
        case .regionCapturing(let ctx), .regionRecordingSelecting(let ctx), .regionRecording(let ctx):
            return ctx
        default:
            return nil
        }
    }

    public var effectivePassThrough: Bool {
        isInteractivePassThrough || isTemporaryPassThroughHeld
    }

    public var shouldCaptureMouseForAnnotation: Bool {
        (isAnnotating || isWhiteboardActive) && !effectivePassThrough
    }

    /// True while an annotation or whiteboard session is in toggled Interactive Pass-Through,
    /// allowing a dynamic global `Esc` hotkey to switch back to active drawing mode while another app is focused.
    public var shouldInterceptGlobalEscapeForPassThrough: Bool {
        (isAnnotating || isWhiteboardActive) && isInteractivePassThrough
    }

    public var anyCursorEffectActive: Bool {
        isCursorHighlightActive || isSpotlightActive || isZoomActive || isLaserPointerActive
    }

    public mutating func whiteboardNextPage() -> Bool {
        whiteboardPages.goToNext()
    }

    public mutating func whiteboardPreviousPage() -> Bool {
        whiteboardPages.goToPrevious()
    }

    public mutating func whiteboardInsertPage() {
        whiteboardPages.insertPageAfterCurrent()
    }

    /// Single declarative visibility derivation for every ScreenMark overlay panel.
    public var overlayVisibility: OverlayVisibilityPlan {
        let suppressCaptureOverlay = isRegionCaptureActive || isAnyRegionRecordingFlowActive
        let suppressControls = suppressCaptureOverlay || isTransientlyHiddenForFullCapture
        let showShortcuts = isShortcutsCheatsheetVisible && !suppressControls
        // Selection has its own Esc. During recording, only a visible effect can claim it.
        let dismissEffects = anyCursorEffectActive && !isRegionCaptureActive && !isRegionRecordingSelectionActive
        return OverlayVisibilityPlan(
            showAnnotationCanvas: isAnnotating || isWhiteboardActive || !screenDocument.isEmpty,
            captureMouseForAnnotation: shouldCaptureMouseForAnnotation && !suppressCaptureOverlay,
            showFloatingToolbar: (isAnnotating || isWhiteboardActive) && showFloatingToolbar && !suppressControls,
            showShortcutsCheatsheet: showShortcuts,
            showCursorEffects: anyCursorEffectActive,
            interceptGlobalEscape: showShortcuts || dismissEffects ||
                (shouldInterceptGlobalEscapeForPassThrough && !suppressCaptureOverlay)
        )
    }

    public var activeDocument: AnnotationDocument {
        get { isWhiteboardActive ? whiteboardDocument : screenDocument }
        set {
            if isWhiteboardActive {
                whiteboardDocument = newValue
            } else {
                screenDocument = newValue
            }
        }
    }

    @discardableResult
    public mutating func beginRegionCapture() -> SuspendedCaptureContext? {
        guard !isAnyRegionRecordingFlowActive else { return nil }
        let wasAnnotating = isAnnotating || isWhiteboardActive
        let ctx = SuspendedCaptureContext(
            wasAnnotating: wasAnnotating,
            wasToolbarVisible: wasAnnotating && showFloatingToolbar,
            wasShortcutsVisible: isShortcutsCheatsheetVisible,
            wasWhiteboardActive: isWhiteboardActive
        )
        phase = .regionCapturing(ctx)
        return ctx
    }

    @discardableResult
    public mutating func finishRegionCapture(settings: AppSettings) -> SuspendedCaptureContext? {
        guard case .regionCapturing(let ctx) = phase else { return nil }
        if ctx.wasAnnotating && settings.autoFinishAnnotationAfterRegionCapture {
            if ctx.wasWhiteboardActive {
                whiteboardDocument.clear()
            } else {
                screenDocument.clear()
            }
            isAnnotating = false
            isWhiteboardActive = false
            isInteractivePassThrough = false
            isTemporaryPassThroughHeld = false
            isShortcutsCheatsheetVisible = false
            phase = .idle
        } else {
            phase = (isAnnotating || isWhiteboardActive) ? .annotating : .idle
        }
        return ctx
    }

    @discardableResult
    public mutating func cancelRegionCapture() -> SuspendedCaptureContext? {
        guard case .regionCapturing(let ctx) = phase else { return nil }
        phase = (isAnnotating || isWhiteboardActive) ? .annotating : .idle
        return ctx
    }

    @discardableResult
    public mutating func beginRegionRecordingSelection() -> SuspendedCaptureContext? {
        guard !isRegionCaptureActive, !isAnyRegionRecordingFlowActive else { return nil }
        let wasAnnotating = isAnnotating || isWhiteboardActive
        let ctx = SuspendedCaptureContext(
            wasAnnotating: wasAnnotating,
            wasToolbarVisible: wasAnnotating && showFloatingToolbar,
            wasShortcutsVisible: isShortcutsCheatsheetVisible,
            wasWhiteboardActive: isWhiteboardActive
        )
        phase = .regionRecordingSelecting(ctx)
        return ctx
    }

    @discardableResult
    public mutating func beginRegionRecording() -> SuspendedCaptureContext? {
        guard case .regionRecordingSelecting(let ctx) = phase else { return nil }
        phase = .regionRecording(ctx)
        return ctx
    }

    @discardableResult
    public mutating func finishRegionRecording() -> SuspendedCaptureContext? {
        guard case .regionRecording(let ctx) = phase else { return nil }
        phase = (isAnnotating || isWhiteboardActive) ? .annotating : .idle
        return ctx
    }

    @discardableResult
    public mutating func cancelRegionRecording() -> SuspendedCaptureContext? {
        switch phase {
        case .regionRecordingSelecting(let ctx), .regionRecording(let ctx):
            phase = (isAnnotating || isWhiteboardActive) ? .annotating : .idle
            return ctx
        default:
            return nil
        }
    }

    public mutating func toggleAnnotation(showControls: Bool, settings: AppSettings) {
        if isAnnotating {
            isAnnotating = false
            isWhiteboardActive = false
            isInteractivePassThrough = false
            isTemporaryPassThroughHeld = false
            isShortcutsCheatsheetVisible = false
            if !isRegionCaptureActive && !isAnyRegionRecordingFlowActive {
                phase = .idle
            }
            if settings.clearAnnotationsOnExit {
                screenDocument.clear()
            }
        } else {
            isAnnotating = true
            showFloatingToolbar = showControls
            isInteractivePassThrough = false
            activeTool = settings.defaultTool
            if !isRegionCaptureActive && !isAnyRegionRecordingFlowActive {
                phase = .annotating
            }
        }
    }

    public mutating func toggleWhiteboard(settings: AppSettings) {
        if isWhiteboardActive {
            isWhiteboardActive = false
            if !isAnnotating && !isRegionCaptureActive && !isAnyRegionRecordingFlowActive {
                phase = .idle
            }
        } else {
            isWhiteboardActive = true
            if whiteboardPages.pageCount == 0 {
                whiteboardPages = WhiteboardPageStack()
            }
            if !isAnnotating {
                isAnnotating = true
                showFloatingToolbar = settings.showFloatingToolbarByDefault
            }
            isInteractivePassThrough = false
            if !isRegionCaptureActive && !isAnyRegionRecordingFlowActive {
                phase = .annotating
            }
        }
    }

    public mutating func adjustEffectSize(delta: Double, settings: inout AppSettings) {
        if isZoomActive {
            settings.zoomLensSize = min(max(settings.zoomLensSize + delta * 1.5, 120.0), 520.0)
        } else if isSpotlightActive {
            settings.spotlightRadius = min(max(settings.spotlightRadius + delta, 50.0), 420.0)
        } else if isCursorHighlightActive {
            settings.cursorSize = min(max(settings.cursorSize + delta * 0.5, 24.0), 180.0)
        } else if isAnnotating || isWhiteboardActive {
            settings.adjustStrokeAndTextSize(stepDelta: delta > 0 ? 1.0 : -1.0)
        }
    }

    public mutating func nextStrokeStyle(settings: AppSettings) -> StrokeColorStyle {
        if settings.useRandomGradient {
            let palette = GradientPalette.random(excluding: lastGradient)
            lastGradient = palette
            return .gradient(palette)
        }
        return .solid(settings.activeSolidColor)
    }
}
