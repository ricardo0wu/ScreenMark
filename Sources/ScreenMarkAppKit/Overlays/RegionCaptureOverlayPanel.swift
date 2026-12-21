import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore
import SwiftUI

public enum RegionCaptureAction {
    case copy(screen: NSScreen, rect: Rect2D, snapshot: CGImage, items: [AnnotationItem])
    case pin(screen: NSScreen, rect: Rect2D, snapshot: CGImage, items: [AnnotationItem])
    case save(screen: NSScreen, rect: Rect2D, snapshot: CGImage, items: [AnnotationItem])
    case hang(screen: NSScreen, rect: Rect2D, snapshot: CGImage, items: [AnnotationItem])
    case ocr(screen: NSScreen, rect: Rect2D, snapshot: CGImage)
    case record(screen: NSScreen, rect: Rect2D)
}

@MainActor
public final class RegionCaptureController {
    private var panels: [RegionCapturePanel] = []
    private var isActive = false
    private var onAction: ((RegionCaptureAction) -> Void)?
    private var onCancelled: (() -> Void)?
    private nonisolated(unsafe) var screenParametersObserver: NSObjectProtocol?

    public init() {}

    deinit {
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func begin(
        snapshots: [CGDirectDisplayID: CGImage],
        settings: AppSettings,
        onAction: @escaping @MainActor (RegionCaptureAction) -> Void,
        onCancelled: @escaping @MainActor () -> Void
    ) {
        cancel(notify: false)
        self.onAction = onAction
        self.onCancelled = onCancelled
        self.isActive = true

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isActive else { return }
                self.cancel(notify: true)
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.set()

        let mousePt = NSEvent.mouseLocation
        var keyPanel: RegionCapturePanel?

        for screen in NSScreen.screens {
            guard let snapshot = snapshots[screen.displayID] else { continue }
            let panel = RegionCapturePanel(
                screen: screen,
                snapshot: snapshot,
                settings: settings,
                onAction: { [weak self] action in
                    self?.complete(action: action)
                },
                onCancel: { [weak self] in
                    self?.cancel(notify: true)
                },
                onSelectionStartedOnScreen: { [weak self] activeDisplayID in
                    self?.clearSelectionOnOtherScreens(except: activeDisplayID)
                }
            )
            panel.orderFrontRegardless()
            panels.append(panel)
            if screen.frame.contains(mousePt) {
                keyPanel = panel
            }
        }

        if let target = keyPanel ?? panels.first {
            target.makeKeyAndOrderFront(nil)
            target.makeFirstResponder(target.selectionView)
            DispatchQueue.main.async { [weak target] in
                guard let target, target.isVisible else { return }
                target.makeKeyAndOrderFront(nil)
                target.makeFirstResponder(target.selectionView)
                NSCursor.crosshair.set()
            }
        }
    }

    public func cancel(notify: Bool = true) {
        removeScreenParametersObserver()
        guard isActive || !panels.isEmpty else { return }
        isActive = false
        for panel in panels {
            panel.selectionView.commitActiveTextIfNeeded()
            panel.orderOut(nil)
        }
        panels.removeAll()
        NSCursor.arrow.set()
        let callback = onCancelled
        onAction = nil
        onCancelled = nil
        if notify {
            callback?()
        }
    }

    private func removeScreenParametersObserver() {
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
            screenParametersObserver = nil
        }
    }

    private func clearSelectionOnOtherScreens(except displayID: CGDirectDisplayID) {
        for panel in panels where panel.displayID != displayID {
            panel.selectionView.resetSelection()
        }
    }

    private func complete(action: RegionCaptureAction) {
        removeScreenParametersObserver()
        guard isActive else { return }
        isActive = false
        for panel in panels {
            panel.selectionView.commitActiveTextIfNeeded()
            panel.orderOut(nil)
        }
        panels.removeAll()
        NSCursor.arrow.set()

        let callback = onAction
        onAction = nil
        onCancelled = nil
        callback?(action)
    }
}

@MainActor
private final class RegionCapturePanel: NSPanel {
    let displayID: CGDirectDisplayID
    let selectionView: RegionCaptureView

    init(
        screen: NSScreen,
        snapshot: CGImage,
        settings: AppSettings,
        onAction: @escaping @MainActor (RegionCaptureAction) -> Void,
        onCancel: @escaping @MainActor () -> Void,
        onSelectionStartedOnScreen: @escaping @MainActor (CGDirectDisplayID) -> Void
    ) {
        self.displayID = screen.displayID
        self.selectionView = RegionCaptureView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            screen: screen,
            snapshot: snapshot,
            settings: settings,
            onAction: onAction,
            onCancel: onCancel,
            onSelectionStartedOnScreen: onSelectionStartedOnScreen
        )
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.level = OverlayWindowLevel.regionCapture.windowLevel
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false
        self.contentView = selectionView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Interactive Region Capture Canvas View (Unified Interaction Engine + Shared InlineTextEditorOverlay)

@MainActor
private final class RegionCaptureView: NSView {
    private let screen: NSScreen
    private let snapshot: CGImage
    private let settings: AppSettings
    private let onAction: @MainActor (RegionCaptureAction) -> Void
    private let onCancel: @MainActor () -> Void
    private let onSelectionStartedOnScreen: @MainActor (CGDirectDisplayID) -> Void

    private var selection = RegionSelectionSession()
    private var selectionRect: Rect2D? { selection.rect }
    private var isAdjusting: Bool { selection.isAdjusting }
    private var windowFrames: [Rect2D] = []
    private var sampledColor: SampledColor?
    private var magnifierCursor: Point2D?

    private var document = AnnotationDocument()
    private var interaction = AnnotationInteractionSession(configuration: .regionCaptureDefault)
    private let textEditor = InlineTextEditorOverlay()
    private let mosaicCache = MosaicPixelCache()

    private let toolbarModel: RegionToolbarModel
    private var toolbarHostingView: NSHostingView<RegionCaptureToolbarView>!
    private var trackingAreaRef: NSTrackingArea?

    init(
        frame: NSRect,
        screen: NSScreen,
        snapshot: CGImage,
        settings: AppSettings,
        onAction: @escaping @MainActor (RegionCaptureAction) -> Void,
        onCancel: @escaping @MainActor () -> Void,
        onSelectionStartedOnScreen: @escaping @MainActor (CGDirectDisplayID) -> Void
    ) {
        self.screen = screen
        self.snapshot = snapshot
        self.settings = settings
        self.onAction = onAction
        self.onCancel = onCancel
        self.onSelectionStartedOnScreen = onSelectionStartedOnScreen
        self.toolbarModel = RegionToolbarModel(settings: settings)
        super.init(frame: frame)

        mosaicCache.setSource(snapshot)
        mosaicCache.prewarm(pixelSize: 12.0, canvasWidth: max(1.0, frame.width))
        syncInteractionConfiguration()
        bindTextEditor()
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.windowFrames = await ShareableWindowService.windowFrames(on: screen)
        }

        let toolbarView = RegionCaptureToolbarView(
            model: toolbarModel,
            onSelectTool: { [weak self] tool in self?.toggleTool(tool) },
            onStyleChanged: { [weak self] updateSize, updateColor in
                self?.handleToolbarStyleChanged(updateSize: updateSize, updateColor: updateColor)
            },
            onUndo: { [weak self] in self?.undoRegionAnnotation() },
            onRedo: { [weak self] in self?.redoRegionAnnotation() },
            onPin: { [weak self] in self?.triggerAction(.pin) },
            onHang: { [weak self] in self?.triggerAction(.hang) },
            onOCR: { [weak self] in self?.triggerAction(.ocr) },
            onCancel: { [weak self] in self?.onCancel() },
            onSave: { [weak self] in self?.triggerAction(.save) },
            onConfirm: { [weak self] in self?.triggerAction(.copy) },
            onRecord: { [weak self] in self?.triggerAction(.record) }
        )
        let hosting = NSHostingView(rootView: toolbarView)
        hosting.isHidden = true
        self.toolbarHostingView = hosting
        addSubview(hosting)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    private func bindTextEditor() {
        textEditor.onCommit = { [weak self] text, origin, fontSize, style, existing in
            guard let self else { return }
            self.execute(self.interaction.commitText(
                text, origin: origin, fontSize: fontSize, style: style, existing: existing,
                settings: self.settings, displayID: nil
            ))
            self.needsDisplay = true
        }
    }

    private func syncInteractionConfiguration() {
        interaction.configuration.mosaicBlockMode = (toolbarModel.mosaicMode == .block)
        interaction.configuration.overrideLineWidth = toolbarModel.currentLineWidth
        interaction.configuration.overrideHighlighterWidth = toolbarModel.currentHighlighterWidth
        interaction.configuration.overrideFontSize = toolbarModel.currentFontSize
        interaction.configuration.overrideMosaicPixelSize = toolbarModel.currentMosaicPixelSize
        interaction.configuration.overrideMosaicBrushWidth = toolbarModel.currentMosaicBrushWidth
    }

    private func syncUndoRedoBadges() {
        toolbarModel.canUndo = document.canUndo
        toolbarModel.canRedo = document.canRedo
    }

    func resetSelection() {
        commitActiveTextIfNeeded()
        selection = RegionSelectionSession()
        document = AnnotationDocument()
        interaction.clearAllState()
        toolbarModel.activeTool = nil
        syncUndoRedoBadges()
        toolbarModel.isVisible = false
        toolbarHostingView.isHidden = true
        needsDisplay = true
    }

    func commitActiveTextIfNeeded() {
        _ = textEditor.commitIfActive()
    }

    private func toggleTool(_ tool: DrawingTool) {
        commitActiveTextIfNeeded()
        if toolbarModel.activeTool == tool {
            toolbarModel.activeTool = nil
            interaction.selectedItemID = nil
        } else {
            toolbarModel.activeTool = tool
            syncInteractionConfiguration()
            if tool == .mosaic {
                mosaicCache.prewarm(pixelSize: toolbarModel.currentMosaicPixelSize, canvasWidth: max(1.0, bounds.width))
            }
        }
        layoutToolbar()
        updateCursorForCurrentMouse()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func handleToolbarStyleChanged(updateSize: Bool, updateColor: Bool) {
        syncInteractionConfiguration()
        if toolbarModel.activeTool == .mosaic {
            mosaicCache.prewarm(pixelSize: toolbarModel.currentMosaicPixelSize, canvasWidth: max(1.0, bounds.width))
        }
        let colorStyle = toolbarModel.nextStrokeStyle()
        if textEditor.isActive {
            textEditor.applyLiveStyleUpdate(
                fontSize: updateSize ? toolbarModel.currentFontSize : nil,
                style: updateColor ? colorStyle : nil
            )
            return
        }
        if (updateSize || updateColor),
           let selID = interaction.selectedItemID,
           let existing = document.item(id: selID) {
            let effSettings = toolbarModel.effectiveSettings(basedOn: settings)
            let updated = AnnotationInteractionSession.applyingStyleUpdate(
                to: existing,
                settings: effSettings,
                colorStyle: colorStyle,
                updateSize: updateSize,
                updateColor: updateColor,
                configuration: interaction.configuration
            )
            guard updated != existing else { return }
            let key = UndoCoalescingKey(itemID: selID, action: updateSize ? "size" : "color")
            _ = document.updateItem(id: selID, newItem: updated, coalescingKey: key)
            syncUndoRedoBadges()
            needsDisplay = true
        }
    }

    private func undoRegionAnnotation() {
        commitActiveTextIfNeeded()
        if document.undo() {
            if let selID = interaction.selectedItemID, document.item(id: selID) == nil {
                interaction.selectedItemID = nil
            }
            syncUndoRedoBadges()
            needsDisplay = true
        }
    }

    private func redoRegionAnnotation() {
        commitActiveTextIfNeeded()
        if document.redo() {
            syncUndoRedoBadges()
            needsDisplay = true
        }
    }

    private enum ActionKind { case copy, pin, save, hang, ocr, record }

    private func triggerAction(_ kind: ActionKind) {
        commitActiveTextIfNeeded()
        guard let rect = selectionRect, rect.width >= 4, rect.height >= 4 else {
            onCancel()
            return
        }
        switch kind {
        case .copy:
            onAction(.copy(screen: screen, rect: rect, snapshot: snapshot, items: document.items))
        case .pin:
            onAction(.pin(screen: screen, rect: rect, snapshot: snapshot, items: document.items))
        case .save:
            onAction(.save(screen: screen, rect: rect, snapshot: snapshot, items: document.items))
        case .hang:
            onAction(.hang(screen: screen, rect: rect, snapshot: snapshot, items: document.items))
        case .ocr:
            onAction(.ocr(screen: screen, rect: rect, snapshot: snapshot))
        case .record:
            onAction(.record(screen: screen, rect: rect))
        }
    }

    private func layoutToolbar() {
        guard isAdjusting, let sel = selectionRect, sel.width >= 8, sel.height >= 8 else {
            toolbarHostingView.isHidden = true
            toolbarModel.isVisible = false
            return
        }
        if selection.isDragging {
            toolbarHostingView.isHidden = true
            return
        }

        toolbarHostingView.isHidden = false
        toolbarModel.isVisible = true
        toolbarHostingView.layoutSubtreeIfNeeded()
        let size = toolbarHostingView.fittingSize
        let pad: CGFloat = 10

        var x = CGFloat(sel.maxX) - size.width
        if x < pad { x = max(pad, CGFloat(sel.minX)) }
        if x + size.width > bounds.maxX - pad {
            x = max(pad, bounds.maxX - size.width - pad)
        }

        var y = CGFloat(sel.minY) - size.height - 10
        if y < pad {
            let aboveY = CGFloat(sel.maxY) + 10
            if aboveY + size.height <= bounds.maxY - pad {
                y = aboveY
            } else {
                y = max(pad, CGFloat(sel.minY) + 12)
            }
        }
        toolbarHostingView.frame = NSRect(x: round(x), y: round(y), width: ceil(size.width), height: ceil(size.height))
    }

    override func updateTrackingAreas() {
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

    override func cursorUpdate(with event: NSEvent) {
        updateCursorForCurrentMouse()
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = Point2D(convert(event.locationInWindow, from: nil))
        magnifierCursor = pt
        let hovered = WindowSnapEngine.hoveredWindow(at: pt, in: windowFrames)
        selection.setHoveredWindow(hovered)
        sampledColor = ColorSampler.sample(
            from: snapshot,
            atViewPoint: pt,
            viewSize: bounds.size,
            backingScale: Double(screen.backingScaleFactor)
        )
        if !isAdjusting || selectionRect == nil {
            needsDisplay = true
        }
        if isAdjusting, let tool = toolbarModel.activeTool, let sel = selectionRect, sel.contains(pt) {
            let needsRedraw = interaction.pointerMoved(
                to: pt,
                modifiers: event.modifierFlags.pointerModifiers,
                activeTool: tool,
                document: document,
                displayID: nil
            )
            if needsRedraw { needsDisplay = true }
        }
        updateCursor(at: pt, modifiers: event.modifierFlags.pointerModifiers)
    }

    private func updateCursorForCurrentMouse() {
        guard let win = window else { return }
        let pt = Point2D(convert(win.mouseLocationOutsideOfEventStream, from: nil))
        updateCursor(at: pt, modifiers: NSEvent.modifierFlags.pointerModifiers)
    }

    private func updateCursor(at pt: Point2D, modifiers: PointerModifiers = []) {
        if !toolbarHostingView.isHidden && toolbarHostingView.frame.contains(pt.cgPoint) {
            NSCursor.arrow.set()
            return
        }
        guard isAdjusting, let sel = selectionRect else {
            NSCursor.crosshair.set()
            return
        }
        if let tool = toolbarModel.activeTool {
            if sel.contains(pt) || interaction.isActivelyDragging {
                interaction
                    .cursorHint(activeTool: tool, modifiers: modifiers)
                    .applyCursor(eraserCursor: AnnotationCanvasView.eraserCursor)
                return
            }
            if let handle = selection.handle(at: pt) {
                applySelectionHandleCursor(handle)
                return
            }
            NSCursor.crosshair.set()
            return
        }
        if let handle = selection.handle(at: pt) {
            applySelectionHandleCursor(handle)
            return
        }
        if sel.contains(pt) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    private func applySelectionHandleCursor(_ handle: RegionSelectionSession.Handle) {
        switch handle {
        case .left, .right:
            NSCursor.resizeLeftRight.set()
        case .top, .bottom:
            NSCursor.resizeUpDown.set()
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            NSCursor.crosshair.set()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.draw(snapshot, in: bounds)

        if let sel = selectionRect, (!document.isEmpty || interaction.previewDraftItem != nil || interaction.selectionRect != nil) {
            ctx.saveGState()
            ctx.clip(to: sel.cgRect)
            let hiddenID = interaction.hiddenItemID(editingTextItemID: textEditor.editingItemID)
            let effectiveSelectedID: UUID? = interaction.previewDraftItem != nil ? nil : interaction.selectedItemID
            AnnotationRenderer.renderAnnotations(
                in: ctx,
                items: document.items,
                draftItem: interaction.previewDraftItem,
                selectionRect: interaction.selectionRect,
                settings: toolbarModel.effectiveSettings(basedOn: settings),
                now: Date().timeIntervalSinceReferenceDate,
                hoveredItemID: interaction.hoveredItemID,
                hoveredMovableID: interaction.hoveredMovableID,
                selectedItemID: effectiveSelectedID,
                hoveredHandle: interaction.hoveredHandle,
                isDeleteBadgeHovered: interaction.isDeleteBadgeHovered,
                hiddenItemID: hiddenID,
                mosaicSourceImage: snapshot,
                mosaicCache: mosaicCache,
                canvasBounds: bounds
            )
            ctx.restoreGState()
        }

        RegionSelectionHUDRenderer.render(
            in: ctx,
            bounds: bounds,
            selectionRect: selectionRect,
            scale: Double(screen.backingScaleFactor),
            isAdjusting: isAdjusting,
            hoveredWindowRect: selection.hoveredWindowRect,
            magnifierCursor: magnifierCursor,
            sampledColor: sampledColor
        )
    }

    // MARK: - Mouse Input

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        let pt = Point2D(convert(event.locationInWindow, from: nil))

        if !toolbarHostingView.isHidden && toolbarHostingView.frame.contains(pt.cgPoint) {
            return
        }

        // If an inline text field is open and user clicked outside it, commit and return immediately
        if textEditor.isActive && !textEditor.contains(pointInHost: pt.cgPoint) {
            commitActiveTextIfNeeded()
            window?.makeFirstResponder(self)
            return
        }

        window?.makeFirstResponder(self)

        // Double-click inside selection while adjusting (no active drawing tool) confirms & copies immediately
        if isAdjusting, toolbarModel.activeTool == nil, event.clickCount == 2,
           let sel = selectionRect, sel.contains(pt) {
            triggerAction(.copy)
            return
        }

        // Phase 2 with an active annotation tool: delegate to unified AnnotationInteractionSession
        if isAdjusting, let tool = toolbarModel.activeTool, let sel = selectionRect {
            if sel.contains(pt) {
                syncInteractionConfiguration()
                let effects = interaction.pointerDown(
                    at: pt,
                    clickCount: event.clickCount,
                    modifiers: event.modifierFlags.pointerModifiers,
                    activeTool: tool,
                    document: document,
                    settings: toolbarModel.effectiveSettings(basedOn: settings),
                    nextStyle: { [toolbarModel] in toolbarModel.nextStrokeStyle() },
                    displayID: nil
                )
                execute(effects)
                updateCursor(at: pt, modifiers: event.modifierFlags.pointerModifiers)
                needsDisplay = true
                return
            }
            if let handle = selection.handle(at: pt) {
                selection.beginResize(handle)
                layoutToolbar()
                return
            }
            return
        }

        // Phase 2 without active tool: resize handle, move interior, or start a fresh selection outside
        if isAdjusting, let sel = selectionRect {
            if let handle = selection.handle(at: pt) {
                selection.beginResize(handle)
                layoutToolbar()
                return
            }
            if sel.contains(pt) {
                NSCursor.closedHand.set()
                selection.beginMove(at: pt)
                layoutToolbar()
                return
            }
            document = AnnotationDocument()
            interaction.clearAllState()
            syncUndoRedoBadges()
        }

        // Phase 1: creating new selection
        onSelectionStartedOnScreen(screen.displayID)
        selection.begin(at: pt)
        layoutToolbar()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = Point2D(convert(event.locationInWindow, from: nil))
        if selection.isDragging {
            selection.update(to: pt, in: Rect2D(bounds))
            needsDisplay = true
            return
        }

        if let tool = toolbarModel.activeTool, let sel = selectionRect {
            let effects = interaction.pointerDragged(
                to: pt,
                modifiers: event.modifierFlags.pointerModifiers,
                activeTool: tool,
                settings: toolbarModel.effectiveSettings(basedOn: settings),
                clampRect: sel
            )
            execute(effects)
            updateCursor(at: pt, modifiers: event.modifierFlags.pointerModifiers)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if selection.isDragging {
            selection.endDrag()
            layoutToolbar()
            updateCursorForCurrentMouse()
            needsDisplay = true
            return
        }

        if interaction.isActivelyDragging, let sel = selectionRect {
            let pt = Point2D(convert(event.locationInWindow, from: nil))
            let effects = interaction.pointerUp(
                at: pt,
                modifiers: event.modifierFlags.pointerModifiers,
                settings: toolbarModel.effectiveSettings(basedOn: settings),
                displayID: nil,
                clampRect: sel
            )
            execute(effects)
            updateCursorForCurrentMouse()
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if toolbarModel.activeTool != nil {
            commitActiveTextIfNeeded()
            toolbarModel.activeTool = nil
            interaction.selectedItemID = nil
            layoutToolbar()
            updateCursorForCurrentMouse()
            needsDisplay = true
        } else {
            onCancel()
        }
    }

    private func execute(_ effects: [InteractionEffect]) {
        for effect in effects {
            switch effect {
            case .commitNew(let item):
                document.append(item)
                syncUndoRedoBadges()
            case .updateExisting(let id, let item, let key):
                _ = document.updateItem(id: id, newItem: item, coalescingKey: key)
                syncUndoRedoBadges()
            case .moveExisting(let id, let dx, let dy, let key):
                _ = document.moveItem(id: id, dx: dx, dy: dy, coalescingKey: key)
                syncUndoRedoBadges()
            case .removeExisting(let id):
                _ = document.removeItem(id: id)
                syncUndoRedoBadges()
            case .eraseAt(let point):
                if document.eraseItem(at: point) {
                    syncUndoRedoBadges()
                }
            case .deleteIntersecting(let rect):
                if document.deleteItems(intersecting: rect) > 0 {
                    syncUndoRedoBadges()
                }
            case .openTextEditor(let request):
                textEditor.open(request: request, in: self)
            case .requestMosaicPrewarm(let pixelSize):
                mosaicCache.prewarm(pixelSize: pixelSize, canvasWidth: max(1.0, bounds.width))
            }
        }
    }

    // MARK: - Keyboard Handling

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if key == "z" {
                if event.modifierFlags.contains(.shift) {
                    redoRegionAnnotation()
                } else {
                    undoRegionAnnotation()
                }
                return
            }
            if key == "c" && isAdjusting {
                triggerAction(.copy)
                return
            }
            if key == "s" && isAdjusting {
                triggerAction(.save)
                return
            }
        }

        switch event.keyCode {
        case 53: // Esc
            if interaction.selectedItemID != nil {
                interaction.selectedItemID = nil
                needsDisplay = true
                return
            }
            onCancel()
            return
        case 36, 76: // Return / Enter -> Confirm & Copy to clipboard
            if isAdjusting {
                triggerAction(.copy)
                return
            }
        case 51, 117: // Backspace / Forward Delete selected annotation
            let effects = interaction.deleteSelected()
            if !effects.isEmpty {
                execute(effects)
                needsDisplay = true
                return
            }
        case 49: // Space: pan while creating
            selection.isSpaceHeld = true
            return
        case 123, 124, 125, 126: // Arrow keys nudge selected annotation OR selection rect
            if interaction.selectedItemID != nil {
                let step: Double = event.modifierFlags.contains(.shift) ? 10.0 : 2.0
                let dx: Double = (event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0))
                let dy: Double = (event.keyCode == 125 ? -step : (event.keyCode == 126 ? step : 0))
                let effects = interaction.nudgeSelected(dx: dx, dy: dy, document: document)
                execute(effects)
                needsDisplay = true
                return
            }
            if isAdjusting {
                let step: Double = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
                let dx = event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0)
                let dy = event.keyCode == 125 ? -step : (event.keyCode == 126 ? step : 0)
                selection.nudge(dx: dx, dy: dy, in: Rect2D(bounds))
                layoutToolbar()
                needsDisplay = true
                return
            }
        default:
            break
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            selection.isSpaceHeld = false
        } else {
            super.keyUp(with: event)
        }
    }
}
