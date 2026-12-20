import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore

@MainActor
public protocol AnnotationCanvasDelegate: AnyObject {
    var currentSettings: AppSettings { get }
    var currentState: PresentationCoordinatorState { get }
    func commitAnnotation(_ item: AnnotationItem)
    func updateAnnotation(id: UUID, newItem: AnnotationItem)
    func moveAnnotation(id: UUID, dx: Double, dy: Double)
    func removeAnnotation(id: UUID)
    func eraseAnnotation(at point: Point2D, displayID: UInt32)
    func deleteAnnotations(intersecting rect: Rect2D, displayID: UInt32)
    func nextStrokeStyle() -> StrokeColorStyle
    func selectTool(_ tool: DrawingTool)
    func selectFavoriteColor(index: Int)
    func toggleRandomGradient()
    func toggleWhiteboard()
    func toggleShortcutsCheatsheet()
    func undoAnnotation()
    func redoAnnotation()
    func clearAnnotations()
    func adjustStrokeWidth(delta: Double)
    func captureFullScreen()
    func captureRegion()
    func enterInteractivePassThrough()
    func exitAnnotationMode()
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

        self.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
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
public final class AnnotationCanvasView: NSView, NSTextFieldDelegate {
    public weak var delegate: AnnotationCanvasDelegate?
    public let displayID: UInt32

    private var draftItem: AnnotationItem?
    private var dragStartPoint: Point2D?
    private var dragCurrentPoints: [Point2D] = []
    private var draftStyle: StrokeColorStyle = .solid(.presentifyRed)
    private var isCommandSelecting = false
    private var selectionRect: Rect2D?
    private var hoveredItemID: UUID?
    private var hoveredMovableID: UUID?
    private var selectedItemID: UUID?
    private var isDeleteBadgeHovered: Bool = false
    private var draggingOriginalItem: AnnotationItem?
    private var draggingStartPoint: Point2D?
    private var draggingDelta: Point2D = Point2D(x: 0, y: 0)
    private var draggingHasMoved: Bool = false
    private var dragStartedFromTextTool: Bool = false
    private var isSpaceHeld: Bool = false
    private var activeTextContainer: NSView?
    private var activeTextBlurView: NSVisualEffectView?
    private var activeTextField: NSTextField?
    private var activeTextOrigin: Point2D?
    private var activeTextStyle: StrokeColorStyle = .solid(.presentifyRed)
    private var activeTextFontSize: Double = 28.0
    private var editingExistingItem: AnnotationItem?
    private var trackingAreaRef: NSTrackingArea?
    private nonisolated(unsafe) var resignKeyObserver: NSObjectProtocol?
    private var liveMosaicSourceImage: CGImage?
    private let liveMosaicCache = MosaicPixelCache()

    public func setLiveMosaicSourceImage(_ image: CGImage?) {
        liveMosaicSourceImage = image
        liveMosaicCache.setSource(image)
        if image != nil, bounds.width > 0 {
            liveMosaicCache.prewarm(pixelSize: 12.0, canvasWidth: bounds.width)
        }
        needsDisplay = true
    }

    public init(frame frameRect: NSRect, displayID: UInt32) {
        self.displayID = displayID
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        self.displayID = CGMainDisplayID()
        super.init(coder: coder)
    }

    deinit {
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
        }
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
        let hadTransientState =
            isSpaceHeld ||
            draftItem != nil ||
            dragStartPoint != nil ||
            !dragCurrentPoints.isEmpty ||
            isCommandSelecting ||
            selectionRect != nil ||
            draggingOriginalItem != nil ||
            draggingHasMoved

        isSpaceHeld = false
        draftItem = nil
        dragStartPoint = nil
        dragCurrentPoints.removeAll()
        isCommandSelecting = false
        selectionRect = nil
        draggingOriginalItem = nil
        draggingStartPoint = nil
        draggingDelta = Point2D(x: 0, y: 0)
        draggingHasMoved = false
        dragStartedFromTextTool = false

        if hadTransientState {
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
        if isDeleteBadgeHovered {
            NSCursor.pointingHand.set()
            return
        }
        if draggingOriginalItem != nil && draggingHasMoved {
            NSCursor.closedHand.set()
            return
        }
        if modifierFlags.contains(.command) {
            NSCursor.disappearingItem.set()
            return
        }
        if isSpaceHeld {
            (hoveredMovableID != nil ? NSCursor.openHand : NSCursor.arrow).set()
            return
        }
        switch delegate.currentState.activeTool {
        case .select:
            (hoveredMovableID != nil ? NSCursor.openHand : NSCursor.arrow).set()
        case .text:
            (hoveredMovableID != nil ? NSCursor.openHand : NSCursor.iBeam).set()
        case .eraser:
            Self.eraserCursor.set()
        case .freehand, .highlighter, .line, .arrow, .rectangle, .circle, .mosaic:
            NSCursor.crosshair.set()
        }
    }

    private static let eraserCursor: NSCursor = {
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

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let delegate else { return }

        let state = delegate.currentState
        let settings = delegate.currentSettings
        let now = Date().timeIntervalSinceReferenceDate

        ctx.clear(bounds)

        if state.isWhiteboardActive {
            CanvasRenderer.renderWhiteboard(in: ctx, bounds: bounds, settings: settings)
        }

        let previewDraft: AnnotationItem? = {
            if let orig = draggingOriginalItem, draggingHasMoved {
                var moved = orig
                moved.geometry = orig.geometry.translated(dx: draggingDelta.x, dy: draggingDelta.y)
                return moved
            }
            return draftItem
        }()

        let hiddenID: UUID? = {
            if let editingID = editingExistingItem?.id { return editingID }
            if let dragID = draggingOriginalItem?.id, draggingHasMoved { return dragID }
            return nil
        }()

        CanvasRenderer.renderAnnotations(
            in: ctx,
            items: state.activeDocument.items(forDisplay: displayID),
            draftItem: previewDraft,
            selectionRect: selectionRect,
            settings: settings,
            now: now,
            hoveredItemID: hoveredItemID,
            hoveredMovableID: hoveredMovableID,
            selectedItemID: draggingHasMoved ? nil : selectedItemID,
            isDeleteBadgeHovered: isDeleteBadgeHovered,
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
        guard let field = activeTextField, let origin = activeTextOrigin, let delegate else { return }
        let rawText = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = editingExistingItem
        let fontSize = activeTextFontSize
        let style = activeTextStyle

        activeTextContainer?.removeFromSuperview()
        activeTextContainer = nil
        activeTextBlurView = nil
        activeTextField = nil
        activeTextOrigin = nil
        editingExistingItem = nil

        if let existing {
            if trimmed.isEmpty {
                delegate.removeAnnotation(id: existing.id)
            } else {
                var updated = existing
                updated.geometry = .text(origin: origin, content: trimmed, fontSize: fontSize)
                updated.style = style
                updated.createdAt = Date().timeIntervalSinceReferenceDate
                delegate.updateAnnotation(id: existing.id, newItem: updated)
            }
            window?.makeFirstResponder(self)
            needsDisplay = true
            return
        }

        guard !trimmed.isEmpty else {
            needsDisplay = true
            return
        }

        let settings = delegate.currentSettings
        let autoErase: TimeInterval? = settings.autoEraseEnabled ? settings.autoEraseDelaySeconds : nil
        let item = AnnotationItem(
            geometry: .text(origin: origin, content: trimmed, fontSize: fontSize),
            style: style,
            lineWidth: settings.strokeWidth,
            opacity: 1.0,
            autoEraseDuration: autoErase,
            displayID: displayID
        )
        delegate.commitAnnotation(item)
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    // MARK: - Mouse Input

    public override func mouseMoved(with event: NSEvent) {
        guard let delegate else { return }
        let point = Point2D(convert(event.locationInWindow, from: nil))
        let tool = delegate.currentState.activeTool
        let shouldHighlightDelete = tool == .eraser || event.modifierFlags.contains(.command)
        let shouldHighlightAnyMovable = !shouldHighlightDelete && (tool == .select || isSpaceHeld)
        let shouldHighlightTextMovable = !shouldHighlightDelete && tool == .text

        var needsRedraw = false

        // Check hover over the top-right `×` delete button of the currently selected annotation
        var newDeleteHover = false
        if let selID = selectedItemID,
           let selItem = delegate.currentState.activeDocument.item(id: selID) {
            let hitRect = GeometryEngine.selectionDeleteButtonRect(for: selItem).expanded(by: 4.0)
            newDeleteHover = hitRect.contains(point)
        }
        if newDeleteHover != isDeleteBadgeHovered {
            isDeleteBadgeHovered = newDeleteHover
            needsRedraw = true
        }

        if shouldHighlightDelete {
            let newHover = delegate.currentState.activeDocument.hitItemID(at: point, displayID: displayID)
            if newHover != hoveredItemID {
                hoveredItemID = newHover
                needsRedraw = true
            }
            if hoveredMovableID != nil {
                hoveredMovableID = nil
                needsRedraw = true
            }
        } else if shouldHighlightAnyMovable {
            if hoveredItemID != nil {
                hoveredItemID = nil
                needsRedraw = true
            }
            let newMovable = delegate.currentState.activeDocument.pickMovableItem(
                at: point,
                displayID: displayID,
                currentlySelectedID: selectedItemID
            )?.id
            if newMovable != hoveredMovableID {
                hoveredMovableID = newMovable
                needsRedraw = true
            }
        } else if shouldHighlightTextMovable {
            if hoveredItemID != nil {
                hoveredItemID = nil
                needsRedraw = true
            }
            let newTextHover = delegate.currentState.activeDocument.hitTextItem(at: point, displayID: displayID)?.id
            if newTextHover != hoveredMovableID {
                hoveredMovableID = newTextHover
                needsRedraw = true
            }
        } else {
            if hoveredItemID != nil || hoveredMovableID != nil {
                hoveredItemID = nil
                hoveredMovableID = nil
                needsRedraw = true
            }
        }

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

        // Clicking the top-right `×` badge on the selected annotation deletes it immediately
        if let selID = selectedItemID,
           let selItem = delegate.currentState.activeDocument.item(id: selID) {
            let deleteHitRect = GeometryEngine.selectionDeleteButtonRect(for: selItem).expanded(by: 4.0)
            if deleteHitRect.contains(point) {
                selectedItemID = nil
                isDeleteBadgeHovered = false
                hoveredMovableID = nil
                delegate.removeAnnotation(id: selID)
                applyToolCursor(modifierFlags: event.modifierFlags)
                needsDisplay = true
                return
            }
        }

        if activeTextField != nil {
            commitActiveTextIfNeeded()
            if delegate.currentState.activeTool == .text,
               let existingText = delegate.currentState.activeDocument.hitTextItem(at: point, displayID: displayID) {
                beginEditingExistingText(existingText)
            }
            return
        }

        // Command-click / Command-drag deletes individual or marquee-selected annotations
        if event.modifierFlags.contains(.command) {
            selectedItemID = nil
            isCommandSelecting = true
            dragStartPoint = point
            selectionRect = Rect2D(from: point, to: point)
            needsDisplay = true
            return
        }

        let tool = delegate.currentState.activeTool

        // Double-clicking an existing text annotation with any non-eraser tool opens inline text editing
        if tool != .eraser,
           event.clickCount >= 2,
           let existingText = delegate.currentState.activeDocument.hitTextItem(at: point, displayID: displayID) {
            selectedItemID = nil
            beginEditingExistingText(existingText)
            return
        }

        // Select/Move tool OR holding Space grabs and drags ANY existing annotation (newest-first + edge grab)
        if tool == .select || isSpaceHeld {
            if let hit = delegate.currentState.activeDocument.pickMovableItem(
                at: point,
                displayID: displayID,
                currentlySelectedID: selectedItemID
            ) {
                selectedItemID = hit.id
                draggingOriginalItem = hit
                draggingStartPoint = point
                draggingDelta = Point2D(x: 0, y: 0)
                draggingHasMoved = false
                dragStartedFromTextTool = false
                NSCursor.closedHand.set()
            } else {
                selectedItemID = nil
            }
            needsDisplay = true
            return
        }

        switch tool {
        case .select:
            break

        case .eraser:
            selectedItemID = nil
            hoveredItemID = nil
            delegate.eraseAnnotation(at: point, displayID: displayID)
            needsDisplay = true
            return

        case .text:
            if let existingText = delegate.currentState.activeDocument.hitTextItem(at: point, displayID: displayID) {
                // Click & drag moves the text; simple click (< 4pt movement) opens inline editor on mouseUp!
                selectedItemID = existingText.id
                draggingOriginalItem = existingText
                draggingStartPoint = point
                draggingDelta = Point2D(x: 0, y: 0)
                draggingHasMoved = false
                dragStartedFromTextTool = true
                needsDisplay = true
            } else {
                selectedItemID = nil
                beginInlineText(at: point)
            }
            return

        case .freehand, .highlighter, .line, .arrow, .rectangle, .circle, .mosaic:
            selectedItemID = nil
            dragStartPoint = point
            dragCurrentPoints = [point]
            draftStyle = delegate.nextStrokeStyle()
            updateDraft(to: point, modifierFlags: event.modifierFlags)
            needsDisplay = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let delegate else { return }
        let point = Point2D(convert(event.locationInWindow, from: nil))

        if draggingOriginalItem != nil, let start = draggingStartPoint {
            let dx = point.x - start.x
            let dy = point.y - start.y
            if !draggingHasMoved && hypot(dx, dy) >= 4.0 {
                draggingHasMoved = true
                NSCursor.closedHand.set()
            }
            if draggingHasMoved {
                draggingDelta = Point2D(x: dx, y: dy)
                needsDisplay = true
            }
            return
        }

        if isCommandSelecting, let start = dragStartPoint {
            selectionRect = Rect2D(from: start, to: point)
            needsDisplay = true
            return
        }

        if delegate.currentState.activeTool == .eraser {
            delegate.eraseAnnotation(at: point, displayID: displayID)
            needsDisplay = true
            return
        }

        guard dragStartPoint != nil else { return }
        dragCurrentPoints.append(point)
        updateDraft(to: point, modifierFlags: event.modifierFlags)
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        guard let delegate else { return }
        let point = Point2D(convert(event.locationInWindow, from: nil))

        if let orig = draggingOriginalItem {
            let didMove = draggingHasMoved
            let delta = draggingDelta
            let fromTextTool = dragStartedFromTextTool

            draggingOriginalItem = nil
            draggingStartPoint = nil
            draggingDelta = Point2D(x: 0, y: 0)
            draggingHasMoved = false
            dragStartedFromTextTool = false

            if didMove {
                delegate.moveAnnotation(id: orig.id, dx: delta.x, dy: delta.y)
                selectedItemID = orig.id
            } else if fromTextTool {
                // User simply clicked an existing text annotation in Text tool -> open inline editor
                beginEditingExistingText(orig)
            }
            applyToolCursor(modifierFlags: event.modifierFlags)
            needsDisplay = true
            return
        }

        if isCommandSelecting, let start = dragStartPoint {
            let rect = Rect2D(from: start, to: point)
            isCommandSelecting = false
            dragStartPoint = nil
            selectionRect = nil

            if rect.width < 6 && rect.height < 6 {
                delegate.eraseAnnotation(at: point, displayID: displayID)
            } else {
                delegate.deleteAnnotations(intersecting: rect, displayID: displayID)
            }
            hoveredItemID = nil
            needsDisplay = true
            return
        }

        guard let draft = draftItem else {
            dragStartPoint = nil
            dragCurrentPoints.removeAll()
            return
        }

        // Control held while finishing a stroke dynamically inverts auto-erase setting (Presentify behavior)
        let settings = delegate.currentSettings
        let controlHeld = event.modifierFlags.contains(.control)
        let shouldAutoErase = controlHeld ? !settings.autoEraseEnabled : settings.autoEraseEnabled

        var finalItem = draft
        finalItem.createdAt = Date().timeIntervalSinceReferenceDate
        finalItem.autoEraseDuration = shouldAutoErase ? settings.autoEraseDelaySeconds : nil
        finalItem.displayID = displayID

        draftItem = nil
        dragStartPoint = nil
        dragCurrentPoints.removeAll()

        delegate.commitAnnotation(finalItem)
        needsDisplay = true
    }

    private func updateDraft(to current: Point2D, modifierFlags: NSEvent.ModifierFlags) {
        guard let delegate, let start = dragStartPoint else { return }
        let settings = delegate.currentSettings
        let tool = delegate.currentState.activeTool
        let shift = modifierFlags.contains(.shift)
        let option = modifierFlags.contains(.option)

        switch tool {
        case .freehand:
            if shift {
                let end = GeometryEngine.snapLine(from: start, to: current)
                draftItem = AnnotationItem(
                    geometry: .line(start: start, end: end),
                    style: draftStyle,
                    lineWidth: settings.strokeWidth,
                    opacity: 1.0
                )
            } else {
                draftItem = AnnotationItem(
                    geometry: .freehand(dragCurrentPoints),
                    style: draftStyle,
                    lineWidth: settings.strokeWidth,
                    opacity: 1.0
                )
            }

        case .highlighter:
            if shift {
                let end = GeometryEngine.snapLine(from: start, to: current)
                draftItem = AnnotationItem(
                    geometry: .line(start: start, end: end),
                    style: draftStyle,
                    lineWidth: settings.highlighterWidth,
                    opacity: settings.highlighterOpacity
                )
            } else {
                draftItem = AnnotationItem(
                    geometry: .highlighter(dragCurrentPoints),
                    style: draftStyle,
                    lineWidth: settings.highlighterWidth,
                    opacity: settings.highlighterOpacity
                )
            }

        case .line:
            let end = shift ? GeometryEngine.snapLine(from: start, to: current) : current
            draftItem = AnnotationItem(
                geometry: .line(start: start, end: end),
                style: draftStyle,
                lineWidth: settings.strokeWidth,
                opacity: 1.0
            )

        case .arrow:
            let end = shift ? GeometryEngine.snapLine(from: start, to: current) : current
            draftItem = AnnotationItem(
                geometry: .arrow(start: start, end: end),
                style: draftStyle,
                lineWidth: settings.strokeWidth,
                opacity: 1.0
            )

        case .rectangle:
            let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
            draftItem = AnnotationItem(
                geometry: .rectangle(rect: rect, filled: option),
                style: draftStyle,
                lineWidth: settings.strokeWidth,
                opacity: 1.0
            )

        case .circle:
            let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
            draftItem = AnnotationItem(
                geometry: .circle(rect: rect, filled: option),
                style: draftStyle,
                lineWidth: settings.strokeWidth,
                opacity: 1.0
            )

        case .mosaic:
            let pixelSize = max(8.0, min(22.0, round(settings.strokeWidth * 2.2)))
            if bounds.width > 0 {
                liveMosaicCache.prewarm(pixelSize: pixelSize, canvasWidth: bounds.width)
            }
            if option {
                let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
                draftItem = AnnotationItem(
                    geometry: .mosaicRect(rect: rect, pixelSize: pixelSize),
                    style: draftStyle,
                    lineWidth: settings.strokeWidth,
                    opacity: 1.0
                )
            } else {
                draftItem = AnnotationItem(
                    geometry: .mosaicStroke(points: dragCurrentPoints, pixelSize: pixelSize),
                    style: draftStyle,
                    lineWidth: settings.highlighterWidth,
                    opacity: 1.0
                )
            }

        case .select, .text, .eraser:
            break
        }
    }

    private func beginEditingExistingText(_ item: AnnotationItem) {
        guard case .text(let origin, let content, let fontSize) = item.geometry else { return }
        editingExistingItem = item
        hoveredMovableID = nil
        openTextEditor(at: origin, initialText: content, fontSize: fontSize, style: item.style)
    }

    private func beginInlineText(at point: Point2D) {
        guard let delegate else { return }
        let settings = delegate.currentSettings
        editingExistingItem = nil
        openTextEditor(
            at: point,
            initialText: "",
            fontSize: settings.textFontSize,
            style: delegate.nextStrokeStyle()
        )
    }

    private func openTextEditor(at point: Point2D, initialText: String, fontSize: Double, style: StrokeColorStyle) {
        activeTextContainer?.removeFromSuperview()
        activeTextContainer = nil
        activeTextBlurView = nil
        activeTextField = nil

        activeTextStyle = style
        activeTextOrigin = point
        activeTextFontSize = fontSize

        let cgFontSize = CGFloat(fontSize)
        let padX: CGFloat = 14
        let padY: CGFloat = 8
        let font = NSFont.systemFont(ofSize: cgFontSize, weight: .semibold)
        let desiredSize = computeTextContainerSize(for: initialText, font: font, padX: padX, padY: padY, originX: point.x)
        let desiredWidth = desiredSize.width
        let containerHeight = desiredSize.height

        let clampedX = max(12.0, min(point.x - Double(padX), Double(bounds.width) - Double(desiredWidth) - 16.0))
        // Anchor top of container to the first line's visual top so multiline text grows downward cleanly
        let firstLineTopY = point.y + Double(cgFontSize) * 1.13 + Double(padY)
        let clampedTopY = min(Double(bounds.height) - 12.0, max(Double(containerHeight) + 12.0, firstLineTopY))
        let clampedY = max(12.0, clampedTopY - Double(containerHeight))

        // Outer shadow wrapper (macOS Spotlight / Keynote floating popover aesthetic)
        let shadowWrapper = NSView(frame: CGRect(x: clampedX, y: clampedY, width: Double(desiredWidth), height: Double(containerHeight)))
        shadowWrapper.wantsLayer = true
        shadowWrapper.shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.32)
            s.shadowBlurRadius = 18
            s.shadowOffset = NSSize(width: 0, height: -6)
            return s
        }()

        // Adaptive frosted Apple glass vibrancy: light frosted glass for dark ink, dark frosted glass for bright ink
        let rgb = style.primaryColor
        let luminance = 0.2126 * rgb.red + 0.7152 * rgb.green + 0.0722 * rgb.blue
        let useLightGlass = luminance < 0.26

        let blurView = NSVisualEffectView(frame: shadowWrapper.bounds)
        blurView.autoresizingMask = [.width, .height]
        blurView.material = useLightGlass ? .popover : .hudWindow
        blurView.appearance = NSAppearance(named: useLightGlass ? .aqua : .darkAqua)
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.wantsLayer = true
        blurView.layer?.cornerRadius = 11
        blurView.layer?.cornerCurve = .continuous
        blurView.layer?.masksToBounds = true
        blurView.layer?.borderWidth = 0.75
        blurView.layer?.borderColor = (useLightGlass
            ? NSColor.black.withAlphaComponent(0.14)
            : NSColor.white.withAlphaComponent(0.28)).cgColor

        // Clean borderless NSTextField centered vertically inside glass container
        let field = NSTextField(frame: NSRect(
            x: padX,
            y: padY - 2,
            width: desiredWidth - padX * 2,
            height: containerHeight - padY * 2 + 2
        ))
        field.autoresizingMask = [.width, .height]
        field.isBordered = false
        field.isBezeled = false
        field.focusRingType = .none
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.usesSingleLineMode = false
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.textColor = NSColor(cgColor: style.primaryColor.cgColor) ?? .labelColor
        field.font = font
        field.placeholderAttributedString = NSAttributedString(
            string: L10n.string("text_input.placeholder"),
            attributes: [
                .font: font,
                .foregroundColor: useLightGlass
                    ? NSColor.black.withAlphaComponent(0.32)
                    : NSColor.white.withAlphaComponent(0.42)
            ]
        )
        field.stringValue = initialText
        field.delegate = self

        blurView.addSubview(field)
        shadowWrapper.addSubview(blurView)
        addSubview(shadowWrapper)

        activeTextContainer = shadowWrapper
        activeTextBlurView = blurView
        activeTextField = field
        needsDisplay = true
        window?.makeFirstResponder(field)

        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(cgColor: style.primaryColor.cgColor) ?? .controlAccentColor
            if !initialText.isEmpty {
                editor.selectedRange = NSRange(location: (initialText as NSString).length, length: 0)
            }
        }
    }

    /// Updates size/thickness and/or color live on an open inline text input box,
    /// OR on ANY currently selected placed annotation (freehand, highlighter, line, arrow, rectangle, circle, or text)!
    public func applyLiveStyleUpdate(
        settings: AppSettings,
        colorStyle: StrokeColorStyle,
        updateSize: Bool,
        updateColor: Bool
    ) {
        if let field = activeTextField,
           let container = activeTextContainer,
           let origin = activeTextOrigin {
            let targetFontSize = updateSize ? settings.textFontSize : activeTextFontSize
            let targetStyle = updateColor ? colorStyle : activeTextStyle
            activeTextFontSize = targetFontSize
            activeTextStyle = targetStyle

            let cgFontSize = CGFloat(targetFontSize)
            let padX: CGFloat = 14
            let padY: CGFloat = 8
            let font = NSFont.systemFont(ofSize: cgFontSize, weight: .semibold)
            let newSize = computeTextContainerSize(for: field.stringValue, font: font, padX: padX, padY: padY, originX: origin.x)

            var frame = container.frame
            let topEdge = frame.maxY
            frame.size = newSize
            frame.origin.y = max(12, topEdge - newSize.height)
            if frame.maxX > bounds.width - 12 {
                frame.origin.x = max(12, bounds.width - 12 - newSize.width)
            }
            if frame.maxY > bounds.height - 12 {
                frame.origin.y = max(12, bounds.height - 12 - newSize.height)
            }
            container.frame = frame

            let rgb = targetStyle.primaryColor
            let luminance = 0.2126 * rgb.red + 0.7152 * rgb.green + 0.0722 * rgb.blue
            let useLightGlass = luminance < 0.26
            if let blur = activeTextBlurView {
                blur.material = useLightGlass ? .popover : .hudWindow
                blur.appearance = NSAppearance(named: useLightGlass ? .aqua : .darkAqua)
                blur.layer?.borderColor = (useLightGlass
                    ? NSColor.black.withAlphaComponent(0.14)
                    : NSColor.white.withAlphaComponent(0.28)).cgColor
            }

            field.font = font
            field.textColor = NSColor(cgColor: rgb.cgColor) ?? .labelColor
            field.placeholderAttributedString = NSAttributedString(
                string: L10n.string("text_input.placeholder"),
                attributes: [
                    .font: font,
                    .foregroundColor: useLightGlass
                        ? NSColor.black.withAlphaComponent(0.32)
                        : NSColor.white.withAlphaComponent(0.42)
                ]
            )
            if let editor = field.currentEditor() as? NSTextView {
                editor.insertionPointColor = NSColor(cgColor: rgb.cgColor) ?? .controlAccentColor
            }
            needsDisplay = true
            return
        }

        // If any placed annotation is currently selected (via Select tool V), resize/recolor it live too!
        if let selID = selectedItemID,
           let delegate,
           var existing = delegate.currentState.activeDocument.item(id: selID) {
            if updateSize {
                switch existing.geometry {
                case .text(let origin, let content, _):
                    existing.geometry = .text(origin: origin, content: content, fontSize: settings.textFontSize)
                    existing.lineWidth = settings.strokeWidth
                case .highlighter:
                    existing.lineWidth = settings.highlighterWidth
                case .line where existing.opacity < 0.99:
                    // Straight-line highlighter stroke created while holding Shift
                    existing.lineWidth = settings.highlighterWidth
                case .mosaicStroke(let pts, _):
                    let pixelSize = max(8.0, min(22.0, round(settings.strokeWidth * 2.2)))
                    existing.geometry = .mosaicStroke(points: pts, pixelSize: pixelSize)
                    existing.lineWidth = settings.highlighterWidth
                case .mosaicRect(let rect, _):
                    let pixelSize = max(8.0, min(22.0, round(settings.strokeWidth * 2.2)))
                    existing.geometry = .mosaicRect(rect: rect, pixelSize: pixelSize)
                case .freehand, .line, .arrow, .rectangle, .circle:
                    existing.lineWidth = settings.strokeWidth
                }
            }
            if updateColor {
                existing.style = colorStyle
            }
            delegate.updateAnnotation(id: selID, newItem: existing)
            needsDisplay = true
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if activeTextField != nil, event.modifierFlags.contains(.command), let delegate {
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

    private func computeTextContainerSize(for text: String, font: NSFont, padX: CGFloat, padY: CGFloat, originX: Double) -> NSSize {
        let lines = text.isEmpty ? [L10n.string("text_input.placeholder")] : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var maxLineW: CGFloat = 0
        for line in lines {
            let sample = line.isEmpty ? " " : line
            let w = (sample as NSString).size(withAttributes: [.font: font]).width
            maxLineW = max(maxLineW, w)
        }
        let maxAvailW = max(200.0, CGFloat(bounds.width) - CGFloat(originX) - 24.0)
        let width = min(maxAvailW, max(168.0, ceil(maxLineW) + padX * 2 + 36.0))
        let lineCount = max(1, lines.count)
        let lineHeight = ceil(font.pointSize * 1.30)
        let maxAvailH = max(80.0, bounds.height - 32.0)
        let height = min(maxAvailH, CGFloat(lineCount) * lineHeight + ceil(font.pointSize * 0.12) + padY * 2)
        return NSSize(width: width, height: height)
    }

    private func resizeActiveTextContainerToFit() {
        guard let field = activeTextField,
              let container = activeTextContainer,
              let origin = activeTextOrigin else { return }
        let font = field.font ?? NSFont.systemFont(ofSize: CGFloat(activeTextFontSize), weight: .semibold)
        let currentText = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        let newSize = computeTextContainerSize(for: currentText, font: font, padX: 14, padY: 8, originX: origin.x)
        var frame = container.frame
        if abs(frame.width - newSize.width) > 2 || abs(frame.height - newSize.height) > 2 {
            let topEdge = frame.maxY
            frame.size = newSize
            frame.origin.y = max(12, topEdge - newSize.height)
            if frame.maxX > bounds.width - 12 {
                frame.origin.x = max(12, bounds.width - 12 - newSize.width)
            }
            if frame.maxY > bounds.height - 12 {
                frame.origin.y = max(12, bounds.height - 12 - newSize.height)
            }
            container.frame = frame
        }
    }

    public func controlTextDidChange(_ obj: Notification) {
        resizeActiveTextContainerToFit()
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Respect active Chinese/CJK IME composition before treating Return or Esc as commit/cancel
        if textView.hasMarkedText() {
            return false
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
                resizeActiveTextContainerToFit()
                return true
            }
            commitActiveTextIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.insertLineBreak(_:)) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            resizeActiveTextContainerToFit()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitActiveTextIfNeeded()
            delegate?.enterInteractivePassThrough()
            return true
        }
        return false
    }

    // MARK: - Keyboard Shortcuts during Annotation

    public override func keyDown(with event: NSEvent) {
        guard let delegate else {
            super.keyDown(with: event)
            return
        }

        // Undo / Redo / Cmd+S Screenshot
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
        }

        switch event.keyCode {
        case 49: // Space (hold to drag any annotation)
            if !isSpaceHeld {
                isSpaceHeld = true
                applyToolCursor(modifierFlags: event.modifierFlags)
            }
            return
        case 123, 124, 125, 126: // Arrow keys nudge selected annotation
            if let selID = selectedItemID {
                let step: Double = event.modifierFlags.contains(.shift) ? 10.0 : 2.0
                switch event.keyCode {
                case 123: delegate.moveAnnotation(id: selID, dx: -step, dy: 0)
                case 124: delegate.moveAnnotation(id: selID, dx: step, dy: 0)
                case 125: delegate.moveAnnotation(id: selID, dx: 0, dy: -step)
                case 126: delegate.moveAnnotation(id: selID, dx: 0, dy: step)
                default: break
                }
                return
            }
        case 53: // Esc: close cheatsheet if open, otherwise toggle into Interactive Pass-Through (pressing Esc again returns to drawing)
            if event.isARepeat { return }
            if delegate.currentState.isShortcutsCheatsheetVisible {
                delegate.toggleShortcutsCheatsheet()
                return
            }
            if selectedItemID != nil {
                selectedItemID = nil
                isDeleteBadgeHovered = false
                needsDisplay = true
            }
            delegate.enterInteractivePassThrough()
            return
        case 51, 117: // Backspace / Forward Delete
            if let selID = selectedItemID {
                selectedItemID = nil
                delegate.removeAnnotation(id: selID)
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
        if event.keyCode == 49 && isSpaceHeld {
            isSpaceHeld = false
            applyToolCursor(modifierFlags: event.modifierFlags)
        } else {
            super.keyUp(with: event)
        }
    }
}
