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

public struct PresentationCoordinatorState: Equatable, Sendable {
    public var isAnnotating: Bool = false
    public var showFloatingToolbar: Bool = true
    public var isWhiteboardActive: Bool = false
    public var isInteractivePassThrough: Bool = false
    public var isTemporaryPassThroughHeld: Bool = false
    public var isShortcutsCheatsheetVisible: Bool = false

    public var isCursorHighlightActive: Bool = false
    public var isSpotlightActive: Bool = false
    public var isZoomActive: Bool = false

    public var activeTool: DrawingTool = .freehand
    public var lastGradient: GradientPalette? = nil

    public var screenDocument = AnnotationDocument()
    public var whiteboardDocument = AnnotationDocument()

    public init() {}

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
        isCursorHighlightActive || isSpotlightActive || isZoomActive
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

    public mutating func toggleAnnotation(showControls: Bool, settings: AppSettings) {
        if isAnnotating {
            isAnnotating = false
            isWhiteboardActive = false
            isInteractivePassThrough = false
            isTemporaryPassThroughHeld = false
            isShortcutsCheatsheetVisible = false
            if settings.clearAnnotationsOnExit {
                screenDocument.clear()
            }
        } else {
            isAnnotating = true
            showFloatingToolbar = showControls
            isInteractivePassThrough = false
            activeTool = settings.defaultTool
        }
    }

    public mutating func toggleWhiteboard(settings: AppSettings) {
        if isWhiteboardActive {
            isWhiteboardActive = false
        } else {
            isWhiteboardActive = true
            if !isAnnotating {
                isAnnotating = true
                showFloatingToolbar = settings.showFloatingToolbarByDefault
            }
            isInteractivePassThrough = false
        }
    }

    public mutating func adjustEffectSize(delta: Double, settings: inout AppSettings) {
        if isZoomActive {
            settings.zoomLensSize = min(max(settings.zoomLensSize + delta * 1.5, 120.0), 520.0)
        } else if isSpotlightActive {
            settings.spotlightRadius = min(max(settings.spotlightRadius + delta, 50.0), 420.0)
        } else if isCursorHighlightActive {
            settings.cursorSize = min(max(settings.cursorSize + delta * 0.5, 24.0), 180.0)
        } else if isAnnotating {
            settings.strokeWidth = min(max(settings.strokeWidth + (delta > 0 ? 1.0 : -1.0), 1.5), 28.0)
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
