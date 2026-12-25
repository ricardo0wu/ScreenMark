import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore

extension NSEvent.ModifierFlags {
    var pointerModifiers: PointerModifiers {
        var result: PointerModifiers = []
        if contains(.shift)   { result.insert(.shift) }
        if contains(.option)  { result.insert(.option) }
        if contains(.command) { result.insert(.command) }
        if contains(.control) { result.insert(.control) }
        return result
    }
}

extension InteractionCursorHint {
    @MainActor
    func applyCursor(eraserCursor: NSCursor) {
        switch self {
        case .arrow:            NSCursor.arrow.set()
        case .crosshair:        NSCursor.crosshair.set()
        case .iBeam:            NSCursor.iBeam.set()
        case .openHand:         NSCursor.openHand.set()
        case .closedHand:       NSCursor.closedHand.set()
        case .pointingHand:     NSCursor.pointingHand.set()
        case .disappearingItem: NSCursor.disappearingItem.set()
        case .eraser:           eraserCursor.set()
        case .resizeLeftRight:  NSCursor.resizeLeftRight.set()
        case .resizeUpDown:     NSCursor.resizeUpDown.set()
        }
    }
}

@MainActor
public protocol AnnotationCanvasDelegate: AnyObject {
    var currentSettings: AppSettings { get }
    var currentState: PresentationCoordinatorState { get }
    func commitAnnotation(_ item: AnnotationItem)
    func updateAnnotation(id: UUID, newItem: AnnotationItem, coalescingKey: UndoCoalescingKey?)
    func moveAnnotation(id: UUID, dx: Double, dy: Double, coalescingKey: UndoCoalescingKey?)
    func removeAnnotation(id: UUID)
    func eraseAnnotation(at point: Point2D, displayID: UInt32)
    func deleteAnnotations(intersecting rect: Rect2D, displayID: UInt32)
    func nextStrokeStyle() -> StrokeColorStyle
    func selectTool(_ tool: DrawingTool)
    func selectFavoriteColor(index: Int)
    func toggleRandomGradient()
    func toggleWhiteboard()
    func whiteboardPreviousPage()
    func whiteboardNextPage()
    func toggleShortcutsCheatsheet()
    func undoAnnotation()
    func redoAnnotation()
    func clearAnnotations()
    func adjustStrokeWidth(delta: Double)
    func captureFullScreen()
    func captureRegion()
    func dismissPresentationOverlay() -> Bool
    func enterInteractivePassThrough()
    func exitAnnotationMode()
}

public extension AnnotationCanvasDelegate {
    func dismissPresentationOverlay() -> Bool {
        guard currentState.overlayVisibility.showShortcutsCheatsheet else { return false }
        toggleShortcutsCheatsheet()
        return true
    }
}

@MainActor
public final class AnnotationOverlayPanel: NSPanel {
    public let canvasView: AnnotationCanvasView

    public init(for screen: NSScreen, delegate: AnnotationCanvasDelegate) {
        self.canvasView = AnnotationCanvasView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            displayID: screen.displayID
        )
        self.canvasView.delegate = delegate

        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = OverlayWindowLevel.annotationCanvas.windowLevel
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false
        self.contentView = canvasView
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }
}

@MainActor
public final class AnnotationCanvasView: NSView {
    public weak var delegate: AnnotationCanvasDelegate?
    public let displayID: UInt32

    private var interaction = AnnotationInteractionSession(configuration: .desktopDefault)
    private let textEditor = InlineTextEditorOverlay()
    private var trackingAreaRef: NSTrackingArea?
    private nonisolated(unsafe) var resignKeyObserver: NSObjectProtocol?
    private var liveMosaicSourceImage: CGImage?
    private let liveMosaicCache = MosaicPixelCache()

    public static let eraserCursor: NSCursor = {
        let size = NSSize(width: 22, height: 22)
        let img = NSImage(size: size)
        img.lockFocus()
        let rect = NSRect(x: 2, y: 2, width: 18, height: 18)
        NSColor.white.withAlphaComponent(0.25).setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor.systemRed.withAlphaComponent(0.9).setStroke()
        let ring = NSBezierPath(ovalIn: rect)
        ring.lineWidth = 2.0
        ring.stroke()
        img.unlockFocus()
        return NSCursor(image: img, hotSpot: NSPoint(x: 11, y: 11))
    }()

    public init(frame frameRect: NSRect, displayID: UInt32) {
        self.displayID = displayID
        super.init(frame: frameRect)
        bindTextEditor()
    }

    required init?(coder: NSCoder) {
        self.displayID = CGMainDisplayID()
        super.init(coder: coder)
        bindTextEditor()
    }

    deinit {
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func bindTextEditor() {
        textEditor.onCommit = { [weak self] text, origin, fontSize, style, existing in
            guard let self, let delegate = self.delegate else { return }
            self.execute(self.interaction.commitText(
                text, origin: origin, fontSize: fontSize, style: style, existing: existing,
                settings: delegate.currentSettings, displayID: self.displayID
            ))
        }

        textEditor.onEscapeAfterCommit = { [weak self] in
            self?.delegate?.enterInteractivePassThrough()
        }
    }

    public func setLiveMosaicSourceImage(_ image: CGImage?) {
        liveMosaicSourceImage = image
        liveMosaicCache.setSource(image)
        if image != nil, bounds.width > 0 {
            liveMosaicCache.prewarm(pixelSize: 12.0, canvasWidth: bounds.width)
        }
        needsDisplay = true
    }

    public override var acceptsFirstResponder: Bool { true }
    public override var isOpaque: Bool { false }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
        if let win = window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.resetTransientInteractionState()
                }
            }
        }
    }

    public override func resignFirstResponder() -> Bool {
        resetTransientInteractionState()
        return super.resignFirstResponder()
    }

    /// Resets held-modifier, drag, marquee, and draft state whenever focus or key status is lost
    /// so keys like Space can never become stuck after app switching or system alerts.
    public func resetTransientInteractionState() {
        if interaction.resetTransientState() {
            applyToolCursor()
            needsDisplay = true
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func cursorUpdate(with event: NSEvent) {
        applyToolCursor(modifierFlags: event.modifierFlags)
    }

    public func applyToolCursor(modifierFlags: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        guard let delegate else { return }
        interaction
            .cursorHint(activeTool: delegate.currentState.activeTool, modifiers: modifierFlags.pointerModifiers)
            .applyCursor(eraserCursor: Self.eraserCursor)
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let delegate else { return }

        let state = delegate.currentState
        let settings = delegate.currentSettings
        let now = Date().timeIntervalSinceReferenceDate

        ctx.clear(bounds)

        if state.isWhiteboardActive {
            WhiteboardRenderer.render(in: ctx, bounds: bounds, settings: settings)
        }

        let hiddenID = interaction.hiddenItemID(editingTextItemID: textEditor.editingItemID)
        let effectiveSelectedID: UUID? = interaction.previewDraftItem != nil ? nil : interaction.selectedItemID

        AnnotationRenderer.renderAnnotations(
            in: ctx,
            items: state.activeDocument.items(forDisplay: displayID),
            draftItem: interaction.previewDraftItem,
            selectionRect: interaction.selectionRect,
            settings: settings,
            now: now,
            hoveredItemID: interaction.hoveredItemID,
            hoveredMovableID: interaction.hoveredMovableID,
            selectedItemID: effectiveSelectedID,
            hoveredHandle: interaction.hoveredHandle,
            isDeleteBadgeHovered: interaction.isDeleteBadgeHovered,
            hiddenItemID: hiddenID,
            mosaicSourceImage: state.isWhiteboardActive ? nil : liveMosaicSourceImage,
            mosaicCache: state.isWhiteboardActive ? nil : liveMosaicCache,
            canvasBounds: bounds
        )
    }

    public func refresh() {
        needsDisplay = true
    }

    public func commitActiveTextIfNeeded() {
        _ = textEditor.commitIfActive()
    }

    // MARK: - Live Style Updates

    public func applyLiveStyleUpdate(
        settings: AppSettings,
        colorStyle: StrokeColorStyle,
        updateSize: Bool,
        updateColor: Bool
    ) {
        if textEditor.isActive {
            textEditor.applyLiveStyleUpdate(
                fontSize: updateSize ? settings.textFontSize : nil,
                style: updateColor ? colorStyle : nil
            )
            return
        }

        if let selID = interaction.selectedItemID,
           let delegate,
           let existing = delegate.currentState.activeDocument.item(id: selID) {
            let updated = AnnotationInteractionSession.applyingStyleUpdate(
                to: existing,
                settings: settings,
                colorStyle: colorStyle,
                updateSize: updateSize,
                updateColor: updateColor
            )
            guard updated != existing else { return }
            let key = UndoCoalescingKey(itemID: selID, action: updateSize ? "size" : "color")
            delegate.updateAnnotation(id: selID, newItem: updated, coalescingKey: key)
            needsDisplay = true
        }
    }

    // MARK: - Mouse Input

    public override func mouseMoved(with event: NSEvent) {
        guard let delegate else { return }
        let point = Point2D(convert(event.locationInWindow, from: nil))
        let needsRedraw = interaction.pointerMoved(
            to: point,
            modifiers: event.modifierFlags.pointerModifiers,
            activeTool: delegate.currentState.activeTool,
            document: delegate.currentState.activeDocument,
            displayID: displayID
        )
        applyToolCursor(modifierFlags: event.modifierFlags)
        if needsRedraw {
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        guard let delegate else { return }
        window?.makeKey()
        window?.makeFirstResponder(self)

        let point = Point2D(convert(event.locationInWindow, from: nil))

        if textEditor.isActive {
            textEditor.commitIfActive()
            if delegate.currentState.activeTool == .text,
               let existingText = delegate.currentState.activeDocument.hitTextItem(at: point, displayID: displayID),
               case .text(let origin, let content, let fontSize) = existingText.geometry {
                textEditor.open(
                    request: TextEditorRequest(
                        origin: origin,
                        initialText: content,
                        fontSize: fontSize,
                        style: existingText.style,
                        editingItem: existingText
                    ),
                    in: self
                )
            }
            return
        }

        let effects = interaction.pointerDown(
            at: point,
            clickCount: event.clickCount,
            modifiers: event.modifierFlags.pointerModifiers,
            activeTool: delegate.currentState.activeTool,
            document: delegate.currentState.activeDocument,
            settings: delegate.currentSettings,
            nextStyle: { delegate.nextStrokeStyle() },
            displayID: displayID
        )
        execute(effects)
        applyToolCursor(modifierFlags: event.modifierFlags)
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let delegate else { return }
        let point = Point2D(convert(event.locationInWindow, from: nil))
        let effects = interaction.pointerDragged(
            to: point,
            modifiers: event.modifierFlags.pointerModifiers,
            activeTool: delegate.currentState.activeTool,
            settings: delegate.currentSettings
        )
        execute(effects)
        applyToolCursor(modifierFlags: event.modifierFlags)
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        guard let delegate else { return }
        let point = Point2D(convert(event.locationInWindow, from: nil))
        let effects = interaction.pointerUp(
            at: point,
            modifiers: event.modifierFlags.pointerModifiers,
            settings: delegate.currentSettings,
            displayID: displayID
        )
        execute(effects)
        applyToolCursor(modifierFlags: event.modifierFlags)
        needsDisplay = true
    }

    private func execute(_ effects: [InteractionEffect]) {
        guard let delegate else { return }
        for effect in effects {
            switch effect {
            case .commitNew(let item):
                delegate.commitAnnotation(item)
            case .updateExisting(let id, let item, let key):
                delegate.updateAnnotation(id: id, newItem: item, coalescingKey: key)
            case .moveExisting(let id, let dx, let dy, let key):
                delegate.moveAnnotation(id: id, dx: dx, dy: dy, coalescingKey: key)
            case .removeExisting(let id):
                delegate.removeAnnotation(id: id)
            case .eraseAt(let point):
                delegate.eraseAnnotation(at: point, displayID: displayID)
            case .deleteIntersecting(let rect):
                delegate.deleteAnnotations(intersecting: rect, displayID: displayID)
            case .openTextEditor(let request):
                textEditor.open(request: request, in: self)
            case .requestMosaicPrewarm(let pixelSize):
                if bounds.width > 0 {
                    liveMosaicCache.prewarm(pixelSize: pixelSize, canvasWidth: bounds.width)
                }
            }
        }
    }

    // MARK: - Keyboard Shortcuts during Annotation

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if textEditor.isActive, event.modifierFlags.contains(.command), let delegate {
            let chars = event.charactersIgnoringModifiers ?? ""
            if chars == "=" || chars == "+" {
                delegate.adjustStrokeWidth(delta: 1.0)
                return true
            }
            if chars == "-" {
                delegate.adjustStrokeWidth(delta: -1.0)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        guard let delegate else {
            super.keyDown(with: event)
            return
        }

        if event.modifierFlags.contains(.command) {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if key == "z" {
                if event.modifierFlags.contains(.shift) {
                    delegate.redoAnnotation()
                } else {
                    delegate.undoAnnotation()
                }
                return
            }
            if key == "s" {
                if event.modifierFlags.contains(.shift) {
                    delegate.captureFullScreen()
                } else {
                    delegate.captureRegion()
                }
                return
            }
            if key == "[" {
                delegate.whiteboardPreviousPage()
                return
            }
            if key == "]" {
                delegate.whiteboardNextPage()
                return
            }
        }

        switch event.keyCode {
        case 49: // Space (hold to drag any annotation)
            if !interaction.isSpaceHeld {
                interaction.setSpaceHeld(true)
                applyToolCursor(modifierFlags: event.modifierFlags)
            }
            return
        case 123, 124, 125, 126: // Arrow keys nudge selected annotation (coalesced undo!)
            if interaction.selectedItemID != nil {
                let step: Double = event.modifierFlags.contains(.shift) ? 10.0 : 2.0
                let dx: Double = (event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0))
                let dy: Double = (event.keyCode == 125 ? -step : (event.keyCode == 126 ? step : 0))
                let effects = interaction.nudgeSelected(
                    dx: dx,
                    dy: dy,
                    document: delegate.currentState.activeDocument
                )
                execute(effects)
                return
            }
        case 53: // Esc
            if event.isARepeat { return }
            if delegate.dismissPresentationOverlay() { return }
            if interaction.selectedItemID != nil {
                interaction.selectedItemID = nil
                needsDisplay = true
            }
            delegate.enterInteractivePassThrough()
            return
        case 51, 117: // Backspace / Forward Delete
            let effects = interaction.deleteSelected()
            if !effects.isEmpty {
                execute(effects)
            } else {
                delegate.clearAnnotations()
            }
            return
        default:
            break
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased(), !chars.isEmpty else {
            super.keyDown(with: event)
            return
        }

        switch chars {
        case "v": delegate.selectTool(.select)
        case "f": delegate.selectTool(.freehand)
        case "h": delegate.selectTool(.highlighter)
        case "l": delegate.selectTool(.line)
        case "a": delegate.selectTool(.arrow)
        case "r": delegate.selectTool(.rectangle)
        case "c": delegate.selectTool(.circle)
        case "m": delegate.selectTool(.mosaic)
        case "b": delegate.selectTool(.gaussianBlur)
        case "n": delegate.selectTool(.numberedBubble)
        case "t": delegate.selectTool(.text)
        case "e": delegate.selectTool(.eraser)
        case "w": delegate.toggleWhiteboard()
        case "s": delegate.captureFullScreen()
        case "x": delegate.captureRegion()
        case "1": delegate.selectFavoriteColor(index: 0)
        case "2": delegate.selectFavoriteColor(index: 1)
        case "3": delegate.selectFavoriteColor(index: 2)
        case "4": delegate.selectFavoriteColor(index: 3)
        case "5": delegate.selectFavoriteColor(index: 4)
        case "6": delegate.toggleRandomGradient()
        case "/": delegate.toggleShortcutsCheatsheet()
        case "[": delegate.adjustStrokeWidth(delta: -1.0)
        case "]": delegate.adjustStrokeWidth(delta: 1.0)
        default:
            super.keyDown(with: event)
        }
    }

    public override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 && interaction.isSpaceHeld {
            interaction.setSpaceHeld(false)
            applyToolCursor(modifierFlags: event.modifierFlags)
        } else {
            super.keyUp(with: event)
        }
    }
}
