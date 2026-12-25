import AppKit
import CoreGraphics
import Foundation
import ImageIO
import QuartzCore
import ScreenMarkCore
import UniformTypeIdentifiers

private struct ClosedPinnedEntry {
    let pngData: Data
    let frame: NSRect
    let alphaValue: CGFloat

    func decodeCGImage() -> CGImage? {
        guard !pngData.isEmpty,
              let source = CGImageSourceCreateWithData(pngData as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

@MainActor
public final class PinnedScreenshotManager {
    public private(set) var panels: [PinnedScreenshotPanel] = []
    private var closedHistory: [ClosedPinnedEntry] = []
    private let maxClosedHistory = 5
    private let pasteboard: any PasteboardWriting

    public var onStateChanged: ((Int, Int) -> Void)?
    public var onPanelCreated: ((PinnedScreenshotPanel) -> Void)?
    public var onPanelWillClose: ((PinnedScreenshotPanel) -> Void)?

    public init(pasteboard: any PasteboardWriting = LivePasteboardWriter()) {
        self.pasteboard = pasteboard
    }

    public var count: Int { panels.count }
    public var closedCount: Int { closedHistory.count }

    @discardableResult
    public func pin(
        cgImage: CGImage,
        pngData: Data,
        atScreenRect screenRect: NSRect,
        alphaValue: CGFloat = 1.0,
        onStatusMessage: @escaping @MainActor (String) -> Void
    ) -> PinnedScreenshotPanel {
        let panel = PinnedScreenshotPanel(
            cgImage: cgImage,
            pngData: pngData,
            initialFrame: screenRect,
            initialAlpha: alphaValue,
            pasteboard: pasteboard,
            onStatusMessage: onStatusMessage
        ) { [weak self] closedPanel in
            self?.recordAndRemove(closedPanel)
        }
        panels.append(panel)
        onPanelCreated?(panel)
        panel.orderFrontRegardless()
        panel.playLiftAppearanceAnimation()
        notifyChanged()
        return panel
    }

    @discardableResult
    public func restoreLastClosed(onStatusMessage: @escaping @MainActor (String) -> Void) -> Bool {
        while let entry = closedHistory.popLast() {
            guard let cgImage = entry.decodeCGImage() else { continue }
            pin(
                cgImage: cgImage,
                pngData: entry.pngData,
                atScreenRect: entry.frame,
                alphaValue: entry.alphaValue,
                onStatusMessage: onStatusMessage
            )
            return true
        }
        notifyChanged()
        return false
    }

    public func refreshLocalization() {
        for panel in panels {
            panel.pinnedView.refreshLocalization()
        }
    }

    public var allPinsHidden: Bool {
        !panels.isEmpty && panels.allSatisfy { !$0.isVisible }
    }

    public func closeTopmost() -> Bool {
        guard let panel = panels.last else { return false }
        panel.pinnedView.onRequestClose?()
        return true
    }

    public func toggleAllVisibility() {
        let shouldShow = allPinsHidden || panels.contains(where: { !$0.isVisible })
        for panel in panels {
            if shouldShow {
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }
    }

    public func closeAll() {
        let copy = panels
        panels.removeAll()
        for panel in copy {
            onPanelWillClose?(panel)
            panel.pinnedView.cancelPendingTasks()
            if !panel.pinnedView.pngData.isEmpty {
                closedHistory.append(ClosedPinnedEntry(
                    pngData: panel.pinnedView.pngData,
                    frame: panel.frame,
                    alphaValue: panel.alphaValue
                ))
            }
            panel.orderOut(nil)
        }
        trimHistory()
        notifyChanged()
    }

    private func recordAndRemove(_ panel: PinnedScreenshotPanel) {
        onPanelWillClose?(panel)
        panel.pinnedView.cancelPendingTasks()
        if !panel.pinnedView.pngData.isEmpty {
            closedHistory.append(ClosedPinnedEntry(
                pngData: panel.pinnedView.pngData,
                frame: panel.frame,
                alphaValue: panel.alphaValue
            ))
            trimHistory()
        }
        panels.removeAll { $0 === panel }
        notifyChanged()

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
            }
        })
    }

    private func trimHistory() {
        if closedHistory.count > maxClosedHistory {
            closedHistory.removeFirst(closedHistory.count - maxClosedHistory)
        }
    }

    private func notifyChanged() {
        onStateChanged?(panels.count, closedHistory.count)
    }
}

@MainActor
public final class PinnedScreenshotPanel: NSPanel {
    public let pinnedView: PinnedScreenshotContentView
    public let baseImageSize: NSSize
    private var currentScale: CGFloat = 1.0
    private let onClose: @MainActor (PinnedScreenshotPanel) -> Void
    private nonisolated(unsafe) var moveObserver: NSObjectProtocol?

    public var onFrameChanged: (() -> Void)?

    public init(
        cgImage: CGImage,
        pngData: Data,
        initialFrame: NSRect,
        initialAlpha: CGFloat = 1.0,
        pasteboard: any PasteboardWriting,
        onStatusMessage: @escaping @MainActor (String) -> Void,
        onClose: @escaping @MainActor (PinnedScreenshotPanel) -> Void
    ) {
        self.baseImageSize = initialFrame.size
        self.onClose = onClose

        self.pinnedView = PinnedScreenshotContentView(
            frame: NSRect(origin: .zero, size: initialFrame.size),
            baseLogicalSize: initialFrame.size,
            cgImage: cgImage,
            pngData: pngData,
            pasteboard: pasteboard,
            onStatusMessage: onStatusMessage
        )

        super.init(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = OverlayWindowLevel.pinnedCard.windowLevel
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        // Native macOS WindowServer compositor shadow automatically follows the rounded alpha shape!
        self.hasShadow = true
        self.alphaValue = initialAlpha
        self.isMovableByWindowBackground = false
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.contentView = pinnedView

        self.pinnedView.onRequestClose = { [weak self] in
            guard let self else { return }
            self.onClose(self)
        }
        self.pinnedView.onRequestScaleDelta = { [weak self] delta in
            self?.adjustScale(by: delta)
        }
        self.pinnedView.onRequestResetScale = { [weak self] in
            self?.setScale(1.0)
        }
        self.pinnedView.onRequestOpacity = { [weak self] alpha in
            self?.alphaValue = alpha
            self?.pinnedView.syncOpacitySlider(alpha)
        }
        self.pinnedView.syncOpacitySlider(initialAlpha)

        self.moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.onFrameChanged?()
            }
        }
    }

    deinit {
        if let observer = moveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    /// Understated native macOS lift-off motion (gentle settle + real WindowServer shadow)
    public func playLiftAppearanceAnimation() {
        pinnedView.playSubtleLiftAnimation()
        let finalFrame = frame
        let liftedFrame = NSRect(
            x: finalFrame.origin.x,
            y: finalFrame.origin.y + 4,
            width: finalFrame.width,
            height: finalFrame.height
        )
        setFrame(liftedFrame, display: true)
        invalidateShadow()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            self.animator().setFrame(finalFrame, display: true)
        }
    }

    public func adjustScale(by delta: CGFloat) {
        setScale(currentScale + delta)
    }

    public func setScale(_ target: CGFloat) {
        let clamped = min(max(target, 0.30), 3.0)
        guard abs(clamped - currentScale) > 0.005 else { return }
        pinnedView.commitActiveTextIfNeeded()
        currentScale = clamped

        let newImgW = max(48, round(baseImageSize.width * clamped))
        let newImgH = max(48, round(baseImageSize.height * clamped))
        let oldCenter = NSPoint(x: frame.midX, y: frame.midY)
        let newFrame = NSRect(
            x: round(oldCenter.x - newImgW / 2.0),
            y: round(oldCenter.y - newImgH / 2.0),
            width: newImgW,
            height: newImgH
        )
        setFrame(newFrame, display: true)
        pinnedView.frame = NSRect(origin: .zero, size: newFrame.size)
        invalidateShadow()
        pinnedView.updateScaleBadge(clamped)
        onFrameChanged?()
    }
}

private final class HoverBarShieldView: NSVisualEffectView {
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}

/// Ultra-slim iShot-inspired frosted glass opacity slider bar pinned along the bottom edge.
/// Absorbs all mouse events so sliding never drags the window or triggers double-click close.
@MainActor
private final class SlimOpacityBarView: NSVisualEffectView {
    var value: CGFloat = 1.0 {
        didSet {
            let clamped = min(max(value, minValue), maxValue)
            if abs(clamped - value) > 0.0001 {
                value = clamped
            }
            sliderTrack.value = clamped
            percentLabel.stringValue = "\(Int(round(clamped * 100)))%"
        }
    }
    var onValueChanged: ((CGFloat) -> Void)?
    var onDraggingChanged: ((Bool) -> Void)?

    private let minValue: CGFloat = 0.15
    private let maxValue: CGFloat = 1.0
    private let sliderTrack = SlimTrackControl()
    private let percentLabel = NSTextField(labelWithString: "100%")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        sliderTrack.minValue = minValue
        sliderTrack.maxValue = maxValue
        sliderTrack.value = value
        sliderTrack.onValueChanged = { [weak self] newVal in
            guard let self else { return }
            self.value = newVal
            self.onValueChanged?(newVal)
        }
        sliderTrack.onDraggingChanged = { [weak self] dragging in
            self?.onDraggingChanged?(dragging)
        }
        addSubview(sliderTrack)

        percentLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        percentLabel.textColor = NSColor.white.withAlphaComponent(0.82)
        percentLabel.alignment = .right
        percentLabel.drawsBackground = false
        addSubview(percentLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func layout() {
        super.layout()
        let labelW: CGFloat = 30
        let padLeft: CGFloat = 9
        let padRight: CGFloat = 7
        let gap: CGFloat = 5
        let trackW = max(24, bounds.width - padLeft - padRight - labelW - gap)
        sliderTrack.frame = NSRect(x: padLeft, y: 0, width: trackW, height: bounds.height)
        percentLabel.frame = NSRect(x: bounds.width - padRight - labelW, y: 2.5, width: labelW, height: 13)
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}

@MainActor
private final class SlimTrackControl: NSView {
    var minValue: CGFloat = 0.15
    var maxValue: CGFloat = 1.0
    var value: CGFloat = 1.0 {
        didSet { needsDisplay = true }
    }
    var onValueChanged: ((CGFloat) -> Void)?
    var onDraggingChanged: ((Bool) -> Void)?
    private var isDragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let knobDiameter: CGFloat = isDragging ? 10.0 : 8.5
        let insetX: CGFloat = 5.5
        let trackW = max(1, bounds.width - insetX * 2)
        let trackH: CGFloat = 2.4
        let midY = bounds.midY

        let ratio = min(max((value - minValue) / max(0.001, maxValue - minValue), 0), 1)
        let knobX = insetX + trackW * ratio

        // Subtle background rail
        let railRect = CGRect(x: insetX, y: midY - trackH / 2, width: trackW, height: trackH)
        let railPath = CGPath(roundedRect: railRect, cornerWidth: trackH / 2, cornerHeight: trackH / 2, transform: nil)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24))
        ctx.addPath(railPath)
        ctx.fillPath()

        // Active filled rail
        let fillW = max(trackH, knobX - insetX)
        let fillRect = CGRect(x: insetX, y: midY - trackH / 2, width: fillW, height: trackH)
        let fillPath = CGPath(roundedRect: fillRect, cornerWidth: trackH / 2, cornerHeight: trackH / 2, transform: nil)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.90))
        ctx.addPath(fillPath)
        ctx.fillPath()

        // Crisp circular macOS knob
        let knobRect = CGRect(
            x: knobX - knobDiameter / 2,
            y: midY - knobDiameter / 2,
            width: knobDiameter,
            height: knobDiameter
        )
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.5, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.98))
        ctx.fillEllipse(in: knobRect)
        ctx.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        onDraggingChanged?(true)
        updateValue(for: event)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        updateValue(for: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        updateValue(for: event)
        isDragging = false
        onDraggingChanged?(false)
        needsDisplay = true
    }

    private func updateValue(for event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let insetX: CGFloat = 5.5
        let trackW = max(1, bounds.width - insetX * 2)
        let ratio = min(max((pt.x - insetX) / trackW, 0), 1)
        let newVal = minValue + ratio * (maxValue - minValue)
        value = newVal
        onValueChanged?(newVal)
    }
}

@MainActor
public final class PinnedScreenshotContentView: NSView {
    public let baseLogicalSize: CGSize
    public let annotationBaseImage: CGImage
    public private(set) var cgImage: CGImage
    public private(set) var pngData: Data
    public private(set) var committedAnnotations: [AnnotationItem] = []
    public private(set) var isReannotating = false

    private let pasteboard: any PasteboardWriting
    private let onStatusMessage: @MainActor (String) -> Void

    public var onRequestClose: (() -> Void)?
    public var onRequestReannotate: (() -> Void)?
    public var onRequestHang: (() -> Void)? {
        didSet { needsLayout = true }
    }
    public var onRequestOCR: (() -> Void)?
    public var onRequestScaleDelta: ((CGFloat) -> Void)?
    public var onRequestResetScale: (() -> Void)?
    public var onRequestOpacity: ((CGFloat) -> Void)?
    public var onReannotationToolbarNeedsLayout: (() -> Void)?
    public var onReannotationFinishRequested: ((_ saveToDisk: Bool) -> Void)?
    public var onReannotationCancelRequested: (() -> Void)?

    private var isHovered = false
    private var isSlidingOpacity = false
    private var isLifting = false
    private var trackingAreaRef: NSTrackingArea?
    private let hoverBar = HoverBarShieldView()
    private let opacityBar = SlimOpacityBarView()
    private var copyButton: NSButton?
    private var saveButton: NSButton?
    private var hangButton: NSButton?
    private var closeButton: NSButton?
    private let scaleLabel = NSTextField(labelWithString: "")
    private nonisolated(unsafe) var scaleFadeTask: Task<Void, Never>?
    private nonisolated(unsafe) var copyResetTask: Task<Void, Never>?
    private nonisolated(unsafe) var liftTask: Task<Void, Never>?

    // In-place re-annotation session state
    private var reannotationSettings = AppSettings()
    internal var reannotationToolbarModel: RegionToolbarModel?
    public private(set) var reannotationDocument = AnnotationDocument()
    private var reannotationInteraction = AnnotationInteractionSession(configuration: .regionCaptureDefault)
    private let textEditor = InlineTextEditorOverlay()
    private let mosaicCache = MosaicPixelCache()
    private var isSpacePanningPin = false
    private var activeTextScaleX: CGFloat = 1.0
    private var activeTextScaleY: CGFloat = 1.0

    public init(
        frame: NSRect,
        baseLogicalSize: CGSize? = nil,
        cgImage: CGImage,
        pngData: Data,
        pasteboard: any PasteboardWriting = LivePasteboardWriter(),
        onStatusMessage: @escaping @MainActor (String) -> Void
    ) {
        self.baseLogicalSize = baseLogicalSize ?? frame.size
        self.annotationBaseImage = cgImage
        self.cgImage = cgImage
        self.pngData = pngData
        self.pasteboard = pasteboard
        self.onStatusMessage = onStatusMessage
        super.init(frame: frame)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupHoverBar()
        setupOpacityBar()
        setupScaleBadge()
        bindTextEditor()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    deinit {
        scaleFadeTask?.cancel()
        copyResetTask?.cancel()
        liftTask?.cancel()
    }

    public func cancelPendingTasks() {
        scaleFadeTask?.cancel()
        scaleFadeTask = nil
        copyResetTask?.cancel()
        copyResetTask = nil
        liftTask?.cancel()
        liftTask = nil
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelPendingTasks()
        }
    }

    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var isOpaque: Bool { false }

    // MARK: - In-Place Re-Annotation Lifecycle

    private var displayScaleX: CGFloat {
        max(0.001, bounds.width / max(1.0, baseLogicalSize.width))
    }

    private var displayScaleY: CGFloat {
        max(0.001, bounds.height / max(1.0, baseLogicalSize.height))
    }

    private var logicalBoundsRect: Rect2D {
        Rect2D(x: 0, y: 0, width: Double(max(1.0, baseLogicalSize.width)), height: Double(max(1.0, baseLogicalSize.height)))
    }

    private func viewToLogical(_ pt: CGPoint) -> Point2D {
        Point2D(x: Double(pt.x / displayScaleX), y: Double(pt.y / displayScaleY))
    }

    private func bindTextEditor() {
        textEditor.onCommit = { [weak self] text, viewOrigin, viewFontSize, style, existing in
            guard let self, self.isReannotating else { return }
            let logicalOrigin = Point2D(
                x: viewOrigin.x / Double(max(0.001, self.activeTextScaleX)),
                y: viewOrigin.y / Double(max(0.001, self.activeTextScaleY))
            )
            let logicalFontSize = max(10.0, viewFontSize / Double(max(0.001, self.activeTextScaleY)))
            let effSettings = self.effectiveReannotationSettings()
            let effects = self.reannotationInteraction.commitText(
                text,
                origin: logicalOrigin,
                fontSize: logicalFontSize,
                style: style,
                existing: existing,
                settings: effSettings,
                displayID: nil
            )
            self.executeReannotationEffects(effects)
            self.needsDisplay = true
        }
    }

    internal func beginReannotation(
        settings: AppSettings,
        initialTool: DrawingTool,
        toolbarModel: RegionToolbarModel
    ) {
        if isReannotating {
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(self)
            needsDisplay = true
            return
        }

        isReannotating = true
        isSpacePanningPin = false
        reannotationSettings = settings
        reannotationToolbarModel = toolbarModel
        reannotationDocument = AnnotationDocument(items: committedAnnotations)
        reannotationInteraction = AnnotationInteractionSession(configuration: .regionCaptureDefault)

        var maxBubble = 0
        for item in committedAnnotations {
            if case .numberedBubble(_, let number) = item.geometry {
                maxBubble = max(maxBubble, number)
            }
        }
        reannotationInteraction.numberedBubbleCounter = NumberedBubbleCounter(nextNumber: maxBubble + 1)

        mosaicCache.setSource(annotationBaseImage)
        toolbarModel.activeTool = initialTool
        toolbarModel.isVisible = true
        syncReannotationConfiguration()
        syncReannotationUndoRedo()

        if initialTool == .mosaic {
            mosaicCache.prewarm(
                pixelSize: toolbarModel.currentMosaicPixelSize,
                canvasWidth: max(1.0, baseLogicalSize.width)
            )
        }

        updateControlsVisibility()
        needsDisplay = true
        updateCursorForCurrentMouse()
    }

    internal func selectReannotationTool(_ tool: DrawingTool) {
        guard isReannotating, let toolbarModel = reannotationToolbarModel else { return }
        commitActiveTextIfNeeded()
        if toolbarModel.activeTool == tool {
            toolbarModel.activeTool = nil
            reannotationInteraction.selectedItemID = nil
        } else {
            toolbarModel.activeTool = tool
            syncReannotationConfiguration()
            if tool == .mosaic {
                mosaicCache.prewarm(
                    pixelSize: toolbarModel.currentMosaicPixelSize,
                    canvasWidth: max(1.0, baseLogicalSize.width)
                )
            }
        }
        onReannotationToolbarNeedsLayout?()
        updateCursorForCurrentMouse()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    internal func handleReannotationStyleChanged(updateSize: Bool, updateColor: Bool) {
        guard isReannotating, let toolbarModel = reannotationToolbarModel else { return }
        syncReannotationConfiguration()
        if toolbarModel.activeTool == .mosaic {
            mosaicCache.prewarm(
                pixelSize: toolbarModel.currentMosaicPixelSize,
                canvasWidth: max(1.0, baseLogicalSize.width)
            )
        }
        let colorStyle = toolbarModel.nextStrokeStyle()
        if textEditor.isActive {
            textEditor.applyLiveStyleUpdate(
                fontSize: updateSize ? max(10.0, toolbarModel.currentFontSize * Double(activeTextScaleY)) : nil,
                style: updateColor ? colorStyle : nil
            )
            return
        }
        if (updateSize || updateColor),
           let selID = reannotationInteraction.selectedItemID,
           let existing = reannotationDocument.item(id: selID) {
            let effSettings = toolbarModel.effectiveSettings(basedOn: reannotationSettings)
            let updated = AnnotationInteractionSession.applyingStyleUpdate(
                to: existing,
                settings: effSettings,
                colorStyle: colorStyle,
                updateSize: updateSize,
                updateColor: updateColor,
                configuration: reannotationInteraction.configuration
            )
            guard updated != existing else { return }
            let key = UndoCoalescingKey(itemID: selID, action: updateSize ? "size" : "color")
            _ = reannotationDocument.updateItem(id: selID, newItem: updated, coalescingKey: key)
            syncReannotationUndoRedo()
            needsDisplay = true
        }
    }

    internal func undoReannotation() {
        guard isReannotating else { return }
        commitActiveTextIfNeeded()
        if reannotationDocument.undo() {
            if let selID = reannotationInteraction.selectedItemID,
               reannotationDocument.item(id: selID) == nil {
                reannotationInteraction.selectedItemID = nil
            }
            syncReannotationUndoRedo()
            needsDisplay = true
        }
    }

    internal func redoReannotation() {
        guard isReannotating else { return }
        commitActiveTextIfNeeded()
        if reannotationDocument.redo() {
            syncReannotationUndoRedo()
            needsDisplay = true
        }
    }

    internal func appendReannotationItem(_ item: AnnotationItem) {
        guard isReannotating else { return }
        reannotationDocument.append(item)
        syncReannotationUndoRedo()
        needsDisplay = true
    }

    public func commitActiveTextIfNeeded() {
        _ = textEditor.commitIfActive()
    }

    @discardableResult
    internal func applyReannotation(copyToClipboard: Bool) -> Bool {
        guard isReannotating else { return false }
        commitActiveTextIfNeeded()

        let finalItems = reannotationDocument.items
        let effSettings = effectiveReannotationSettings()

        guard let composited = PinAnnotationCompositor.renderComposite(
            baseImage: annotationBaseImage,
            logicalSize: baseLogicalSize,
            items: finalItems,
            settings: effSettings
        ), let encodedPNG = Self.encodePNG(from: composited) else {
            return false
        }

        cgImage = composited
        pngData = encodedPNG
        committedAnnotations = finalItems
        cleanupReannotationSession()

        if copyToClipboard {
            pasteboard.writeImage(pngData: encodedPNG, cgImage: composited, playSound: false)
            flashCopyCheckmark()
        }
        return true
    }

    internal func cancelReannotation() {
        guard isReannotating else { return }
        textEditor.dismissWithoutCommit()
        cleanupReannotationSession()
    }

    private func cleanupReannotationSession() {
        isReannotating = false
        isSpacePanningPin = false
        reannotationInteraction.clearAllState()
        reannotationDocument = AnnotationDocument()
        reannotationToolbarModel?.isVisible = false
        reannotationToolbarModel = nil
        mosaicCache.setSource(nil)
        updateControlsVisibility()
        NSCursor.arrow.set()
        needsDisplay = true
    }

    private func effectiveReannotationSettings() -> AppSettings {
        reannotationToolbarModel?.effectiveSettings(basedOn: reannotationSettings) ?? reannotationSettings
    }

    private func syncReannotationConfiguration() {
        guard let toolbarModel = reannotationToolbarModel else { return }
        reannotationInteraction.configuration.mosaicBlockMode = (toolbarModel.mosaicMode == .block)
        reannotationInteraction.configuration.overrideLineWidth = toolbarModel.currentLineWidth
        reannotationInteraction.configuration.overrideHighlighterWidth = toolbarModel.currentHighlighterWidth
        reannotationInteraction.configuration.overrideFontSize = toolbarModel.currentFontSize
        reannotationInteraction.configuration.overrideMosaicPixelSize = toolbarModel.currentMosaicPixelSize
        reannotationInteraction.configuration.overrideMosaicBrushWidth = toolbarModel.currentMosaicBrushWidth
    }

    private func syncReannotationUndoRedo() {
        reannotationToolbarModel?.canUndo = reannotationDocument.canUndo
        reannotationToolbarModel?.canRedo = reannotationDocument.canRedo
    }

    private func executeReannotationEffects(_ effects: [InteractionEffect]) {
        for effect in effects {
            switch effect {
            case .commitNew(let item):
                reannotationDocument.append(item)
                syncReannotationUndoRedo()
            case .updateExisting(let id, let item, let key):
                _ = reannotationDocument.updateItem(id: id, newItem: item, coalescingKey: key)
                syncReannotationUndoRedo()
            case .moveExisting(let id, let dx, let dy, let key):
                _ = reannotationDocument.moveItem(id: id, dx: dx, dy: dy, coalescingKey: key)
                syncReannotationUndoRedo()
            case .removeExisting(let id):
                _ = reannotationDocument.removeItem(id: id)
                syncReannotationUndoRedo()
            case .eraseAt(let point):
                if reannotationDocument.eraseItem(at: point) {
                    syncReannotationUndoRedo()
                }
            case .deleteIntersecting(let rect):
                if reannotationDocument.deleteItems(intersecting: rect) > 0 {
                    syncReannotationUndoRedo()
                }
            case .openTextEditor(let request):
                activeTextScaleX = displayScaleX
                activeTextScaleY = displayScaleY
                let scaledRequest = TextEditorRequest(
                    origin: Point2D(
                        x: request.origin.x * Double(activeTextScaleX),
                        y: request.origin.y * Double(activeTextScaleY)
                    ),
                    initialText: request.initialText,
                    fontSize: max(10.0, request.fontSize * Double(activeTextScaleY)),
                    style: request.style,
                    editingItem: request.editingItem
                )
                textEditor.open(request: scaledRequest, in: self)
            case .requestMosaicPrewarm(let pixelSize):
                mosaicCache.prewarm(pixelSize: pixelSize, canvasWidth: max(1.0, baseLogicalSize.width))
            }
        }
    }

    private static func encodePNG(from cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return data as Data
    }

    public func playSubtleLiftAnimation() {
        isLifting = true
        needsDisplay = true
        liftTask?.cancel()
        liftTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            self?.isLifting = false
            self?.needsDisplay = true
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func cursorUpdate(with event: NSEvent) {
        updateCursorForCurrentMouse()
    }

    public func syncOpacitySlider(_ alpha: CGFloat) {
        opacityBar.value = alpha
    }

    public func setControlsVisibleForPreview(_ visible: Bool) {
        isHovered = visible
        updateControlsVisibility()
        needsDisplay = true
    }

    private func updateControlsVisibility() {
        if isReannotating {
            hoverBar.isHidden = true
            opacityBar.isHidden = true
            return
        }
        let show = isHovered || isSlidingOpacity
        hoverBar.isHidden = !show
        let hasRoomForSlider = bounds.width >= 96 && bounds.height >= 48
        opacityBar.isHidden = !(show && hasRoomForSlider)
    }

    public override func layout() {
        super.layout()
        let showHang = onRequestHang != nil && bounds.width >= 126
        let barW: CGFloat = showHang ? 112 : 86
        let barH: CGFloat = 26
        hangButton?.isHidden = !showHang
        closeButton?.frame = NSRect(x: barW - 29, y: 2, width: 24, height: 22)
        hoverBar.frame = NSRect(
            x: max(6, bounds.width - barW - 8),
            y: max(6, bounds.height - barH - 8),
            width: barW,
            height: barH
        )

        // Slim bottom-centered iShot-style opacity bar (18pt tall)
        let opW = min(max(112, round(bounds.width * 0.46)), min(176, bounds.width - 16))
        let opH: CGFloat = 18
        opacityBar.frame = NSRect(
            x: round((bounds.width - opW) / 2.0),
            y: 7,
            width: max(60, opW),
            height: opH
        )

        let lblW: CGFloat = 52
        let lblH: CGFloat = 22
        scaleLabel.frame = NSRect(x: 10, y: max(8, bounds.height - lblH - 8), width: lblW, height: lblH)
        updateControlsVisibility()
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let rect = bounds
        guard rect.width > 4 && rect.height > 4 else { return }
        let cornerRadius: CGFloat = min(10.0, min(rect.width, rect.height) * 0.15)
        let cardPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        // 1. Crisp Retina screenshot clipped to native Apple continuous-feel rounded rect
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(isReannotating ? annotationBaseImage : cgImage, in: rect)

        // Live in-place annotations rendered in logical base-image coordinates scaled to current zoom
        if isReannotating {
            ctx.saveGState()
            ctx.scaleBy(x: displayScaleX, y: displayScaleY)
            let hiddenID = reannotationInteraction.hiddenItemID(editingTextItemID: textEditor.editingItemID)
            let effectiveSelectedID: UUID? = reannotationInteraction.previewDraftItem != nil ? nil : reannotationInteraction.selectedItemID
            AnnotationRenderer.renderAnnotations(
                in: ctx,
                items: reannotationDocument.items,
                draftItem: reannotationInteraction.previewDraftItem,
                selectionRect: reannotationInteraction.selectionRect,
                settings: effectiveReannotationSettings(),
                now: Date().timeIntervalSinceReferenceDate,
                hoveredItemID: reannotationInteraction.hoveredItemID,
                hoveredMovableID: reannotationInteraction.hoveredMovableID,
                selectedItemID: effectiveSelectedID,
                hoveredHandle: reannotationInteraction.hoveredHandle,
                isDeleteBadgeHovered: reannotationInteraction.isDeleteBadgeHovered,
                hiddenItemID: hiddenID,
                mosaicSourceImage: annotationBaseImage,
                mosaicCache: mosaicCache,
                canvasBounds: CGRect(origin: .zero, size: baseLogicalSize)
            )
            ctx.restoreGState()
        }

        // 2. Subtle inner edge vignette gradient (barely-there macOS window bevel depth, zero colored border!)
        let cs = CGColorSpaceCreateDeviceRGB()
        let edgeDepth: CGFloat = 10.0
        // Soft bottom depth shade
        if let bottomShade = CGGradient(
            colorsSpace: cs,
            colors: [CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.09), CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.0)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                bottomShade,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.minY + edgeDepth),
                options: []
            )
        }
        // Soft top glass sheen
        if let topSheen = CGGradient(
            colorsSpace: cs,
            colors: [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: isLifting ? 0.24 : 0.12), CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                topSheen,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.maxY - edgeDepth),
                options: []
            )
        }
        ctx.restoreGState()

        if isReannotating {
            // Crisp cyan-blue accent border indicating active re-annotation mode
            ctx.saveGState()
            ctx.setStrokeColor(CGColor(srgbRed: 0.22, green: 0.714, blue: 1.0, alpha: 0.92))
            ctx.setLineWidth(2.0)
            let accentRect = rect.insetBy(dx: 1.0, dy: 1.0)
            ctx.addPath(CGPath(
                roundedRect: accentRect,
                cornerWidth: max(1, cornerRadius - 1.0),
                cornerHeight: max(1, cornerRadius - 1.0),
                transform: nil
            ))
            ctx.strokePath()
            ctx.restoreGState()
            return
        }

        // 3. Seamless Apple macOS hairline treatment:
        //    (a) Ultra-fine outer dark hairline (0.5pt) for light desktops
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: isHovered ? 0.22 : 0.15))
        ctx.setLineWidth(0.75)
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.375, dy: 0.375), cornerWidth: max(1, cornerRadius - 0.375), cornerHeight: max(1, cornerRadius - 0.375), transform: nil))
        ctx.strokePath()
        ctx.restoreGState()

        //    (b) Vertical specular white inner hairline gradient (top brighter -> bottom softer) for dark desktops
        ctx.saveGState()
        let innerRect = rect.insetBy(dx: 1.0, dy: 1.0)
        let innerPath = CGPath(roundedRect: innerRect, cornerWidth: max(1, cornerRadius - 1.0), cornerHeight: max(1, cornerRadius - 1.0), transform: nil)
        let strokedInner = innerPath.copy(strokingWithWidth: 1.0, lineCap: .round, lineJoin: .round, miterLimit: 4)
        ctx.addPath(strokedInner)
        ctx.clip()
        let topAlpha: CGFloat = isLifting ? 0.62 : (isHovered ? 0.50 : 0.34)
        let midAlpha: CGFloat = isHovered ? 0.20 : 0.13
        let botAlpha: CGFloat = isHovered ? 0.12 : 0.06
        let rimColors = [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: topAlpha),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: midAlpha),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: botAlpha)
        ] as CFArray
        if let rimGrad = CGGradient(colorsSpace: cs, colors: rimColors, locations: [0.0, 0.35, 1.0]) {
            ctx.drawLinearGradient(
                rimGrad,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    public func updateScaleBadge(_ scale: CGFloat) {
        let pct = Int(round(scale * 100))
        scaleLabel.stringValue = "\(pct)%"
        scaleLabel.isHidden = false
        scaleFadeTask?.cancel()
        scaleFadeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.scaleLabel.isHidden = true
        }
    }

    // MARK: - Mouse & Keyboard Interaction

    private func updateCursorForCurrentMouse() {
        guard isReannotating, let win = window else {
            NSCursor.arrow.set()
            return
        }
        let viewPt = convert(win.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(viewPt) else {
            NSCursor.arrow.set()
            return
        }
        if isSpacePanningPin || reannotationToolbarModel?.activeTool == nil {
            NSCursor.openHand.set()
            return
        }
        if let tool = reannotationToolbarModel?.activeTool {
            reannotationInteraction
                .cursorHint(activeTool: tool, modifiers: NSEvent.modifierFlags.pointerModifiers)
                .applyCursor(eraserCursor: AnnotationCanvasView.eraserCursor)
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateControlsVisibility()
        needsDisplay = true
        if isReannotating {
            updateCursorForCurrentMouse()
        }
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateControlsVisibility()
        needsDisplay = true
        if isReannotating {
            NSCursor.arrow.set()
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        guard isReannotating else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        guard bounds.contains(viewPt) else {
            NSCursor.arrow.set()
            return
        }
        if isSpacePanningPin || reannotationToolbarModel?.activeTool == nil {
            NSCursor.openHand.set()
            return
        }
        if let tool = reannotationToolbarModel?.activeTool {
            let logicalPt = viewToLogical(viewPt)
            let needsRedraw = reannotationInteraction.pointerMoved(
                to: logicalPt,
                modifiers: event.modifierFlags.pointerModifiers,
                activeTool: tool,
                document: reannotationDocument,
                displayID: nil
            )
            if needsRedraw { needsDisplay = true }
            reannotationInteraction
                .cursorHint(activeTool: tool, modifiers: event.modifierFlags.pointerModifiers)
                .applyCursor(eraserCursor: AnnotationCanvasView.eraserCursor)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeKey()

        if isReannotating {
            let viewPt = convert(event.locationInWindow, from: nil)
            if textEditor.isActive && !textEditor.contains(pointInHost: viewPt) {
                commitActiveTextIfNeeded()
                window?.makeFirstResponder(self)
                return
            }
            window?.makeFirstResponder(self)

            if isSpacePanningPin || reannotationToolbarModel?.activeTool == nil {
                NSCursor.closedHand.set()
                window?.performDrag(with: event)
                updateCursorForCurrentMouse()
                return
            }

            guard let tool = reannotationToolbarModel?.activeTool,
                  let toolbarModel = reannotationToolbarModel else { return }
            syncReannotationConfiguration()
            let logicalPt = viewToLogical(viewPt)
            let effects = reannotationInteraction.pointerDown(
                at: logicalPt,
                clickCount: event.clickCount,
                modifiers: event.modifierFlags.pointerModifiers,
                activeTool: tool,
                document: reannotationDocument,
                settings: effectiveReannotationSettings(),
                nextStyle: { toolbarModel.nextStrokeStyle() },
                displayID: nil
            )
            executeReannotationEffects(effects)
            updateCursorForCurrentMouse()
            needsDisplay = true
            return
        }

        window?.makeFirstResponder(self)
        if event.clickCount >= 2 {
            onRequestReannotate?()
            return
        }
        window?.performDrag(with: event)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isReannotating,
              let tool = reannotationToolbarModel?.activeTool,
              reannotationInteraction.isActivelyDragging else {
            return
        }
        let viewPt = convert(event.locationInWindow, from: nil)
        let logicalPt = viewToLogical(viewPt)
        let effects = reannotationInteraction.pointerDragged(
            to: logicalPt,
            modifiers: event.modifierFlags.pointerModifiers,
            activeTool: tool,
            settings: effectiveReannotationSettings(),
            clampRect: logicalBoundsRect
        )
        executeReannotationEffects(effects)
        updateCursorForCurrentMouse()
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        guard isReannotating, reannotationInteraction.isActivelyDragging else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let logicalPt = viewToLogical(viewPt)
        let effects = reannotationInteraction.pointerUp(
            at: logicalPt,
            modifiers: event.modifierFlags.pointerModifiers,
            settings: effectiveReannotationSettings(),
            displayID: nil,
            clampRect: logicalBoundsRect
        )
        executeReannotationEffects(effects)
        updateCursorForCurrentMouse()
        needsDisplay = true
    }

    public override func scrollWheel(with event: NSEvent) {
        let rawDelta = event.scrollingDeltaY
        guard abs(rawDelta) > 0.1 else { return }
        let step: CGFloat = event.hasPreciseScrollingDeltas ? (rawDelta * 0.0045) : (rawDelta * 0.05)
        onRequestScaleDelta?(step)
    }

    public override func rightMouseDown(with event: NSEvent) {
        if isReannotating {
            if let toolbarModel = reannotationToolbarModel, toolbarModel.activeTool != nil {
                commitActiveTextIfNeeded()
                toolbarModel.activeTool = nil
                reannotationInteraction.selectedItemID = nil
                onReannotationToolbarNeedsLayout?()
                updateCursorForCurrentMouse()
                needsDisplay = true
            }
            return
        }
        NSMenu.popUpContextMenu(makePinContextMenu(), with: event, for: self)
    }

    func makePinContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(L10n.string("pin.menu.copy"), action: #selector(copyToClipboard)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.save_png"), action: #selector(saveAsPNG)))
        if onRequestHang != nil {
            menu.addItem(makeMenuItem(L10n.string("pin.menu.hang"), action: #selector(hangOnClothesline)))
        }
        menu.addItem(makeMenuItem(L10n.string("pin.menu.ocr"), action: #selector(runOCR)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.reannotate"), action: #selector(reannotate)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(L10n.string("pin.menu.reset_scale"), action: #selector(resetScale)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.opacity_100"), action: #selector(setOpacity100)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.opacity_75"), action: #selector(setOpacity75)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.opacity_45"), action: #selector(setOpacity45)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(L10n.string("pin.menu.close"), action: #selector(closeSelf)))
        return menu
    }

    public override func keyDown(with event: NSEvent) {
        if isReannotating {
            handleReannotationKeyDown(event)
            return
        }
        if event.keyCode == 53 { // Esc
            onRequestClose?()
            return
        }
        if event.modifierFlags.contains(.command) {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if key == "c" { copyToClipboard(); return }
            if key == "s" { saveAsPNG(); return }
            if key == "w" { onRequestClose?(); return }
            if key == "0" { onRequestResetScale?(); return }
        }
        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        if isReannotating && event.keyCode == 49 {
            isSpacePanningPin = false
            updateCursorForCurrentMouse()
            return
        }
        super.keyUp(with: event)
    }

    private func handleReannotationKeyDown(_ event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if key == "z" {
                if event.modifierFlags.contains(.shift) {
                    redoReannotation()
                } else {
                    undoReannotation()
                }
                return
            }
            if key == "c" {
                onReannotationFinishRequested?(false)
                return
            }
            if key == "s" {
                onReannotationFinishRequested?(true)
                return
            }
            if key == "0" {
                onRequestResetScale?()
                return
            }
            if key == "w" {
                onReannotationCancelRequested?()
                onRequestClose?()
                return
            }
        }

        switch event.keyCode {
        case 53: // Esc
            if reannotationInteraction.selectedItemID != nil {
                reannotationInteraction.selectedItemID = nil
                needsDisplay = true
                return
            }
            onReannotationCancelRequested?()
            return
        case 36, 76: // Return / Enter -> apply annotations & copy
            onReannotationFinishRequested?(false)
            return
        case 51, 117: // Backspace / Delete selected annotation
            let effects = reannotationInteraction.deleteSelected()
            if !effects.isEmpty {
                executeReannotationEffects(effects)
                needsDisplay = true
                return
            }
        case 49: // Space -> temporarily pan pin window
            isSpacePanningPin = true
            updateCursorForCurrentMouse()
            return
        case 123, 124, 125, 126: // Arrow keys nudge selected annotation
            if reannotationInteraction.selectedItemID != nil {
                let step: Double = event.modifierFlags.contains(.shift) ? 10.0 : 2.0
                let dx: Double = (event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0))
                let dy: Double = (event.keyCode == 125 ? -step : (event.keyCode == 126 ? step : 0))
                let effects = reannotationInteraction.nudgeSelected(dx: dx, dy: dy, document: reannotationDocument)
                executeReannotationEffects(effects)
                needsDisplay = true
                return
            }
        default:
            break
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased(), !chars.isEmpty,
              let toolbarModel = reannotationToolbarModel else {
            super.keyDown(with: event)
            return
        }

        switch chars {
        case "v": selectReannotationTool(.select)
        case "f": selectReannotationTool(.freehand)
        case "h": selectReannotationTool(.highlighter)
        case "l": selectReannotationTool(.line)
        case "a": selectReannotationTool(.arrow)
        case "r": selectReannotationTool(.rectangle)
        case "c": selectReannotationTool(.circle)
        case "m": selectReannotationTool(.mosaic)
        case "b": selectReannotationTool(.gaussianBlur)
        case "n": selectReannotationTool(.numberedBubble)
        case "t": selectReannotationTool(.text)
        case "e": selectReannotationTool(.eraser)
        case "1", "2", "3", "4", "5":
            if let idx = Int(chars).map({ $0 - 1 }), idx < toolbarModel.colors.count {
                toolbarModel.useRandomGradient = false
                toolbarModel.selectedColorIndex = idx
                handleReannotationStyleChanged(updateSize: false, updateColor: true)
            }
        case "6":
            toolbarModel.useRandomGradient.toggle()
            handleReannotationStyleChanged(updateSize: false, updateColor: true)
        case "[":
            toolbarModel.strokeSizeTier = max(0, toolbarModel.strokeSizeTier - 1)
            handleReannotationStyleChanged(updateSize: true, updateColor: false)
        case "]":
            toolbarModel.strokeSizeTier = min(2, toolbarModel.strokeSizeTier + 1)
            handleReannotationStyleChanged(updateSize: true, updateColor: false)
        default:
            super.keyDown(with: event)
        }
    }

    // MARK: - Actions

    @objc private func copyToClipboard() {
        pasteboard.writeImage(pngData: pngData, cgImage: cgImage, playSound: false)
        flashCopyCheckmark()
        onStatusMessage(L10n.string("pin.status.copied"))
    }

    private func flashCopyCheckmark() {
        guard let btn = copyButton else { return }
        btn.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: L10n.string("pin.a11y.copied"))
        btn.contentTintColor = .systemGreen
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor [weak btn] in
            try? await Task.sleep(for: .seconds(1.1))
            guard !Task.isCancelled else { return }
            btn?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: L10n.string("pin.a11y.copy"))
            btn?.contentTintColor = .labelColor
        }
    }

    @objc internal func saveAsPNG() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        panel.nameFieldStringValue = "ScreenMark_Pin_\(formatter.string(from: Date())).png"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try pngData.write(to: url)
                onStatusMessage(L10n.format("pin.status.saved", url.lastPathComponent))
            } catch {
                onStatusMessage(L10n.format("pin.status.save_failed", error.localizedDescription))
            }
        }
    }

    @objc private func runOCR() { onRequestOCR?() }
    @objc private func hangOnClothesline() { onRequestHang?() }
    @objc private func reannotate() { onRequestReannotate?() }

    @objc private func resetScale() { onRequestResetScale?() }
    @objc private func setOpacity100() { onRequestOpacity?(1.0) }
    @objc private func setOpacity75()  { onRequestOpacity?(0.75) }
    @objc private func setOpacity45()  { onRequestOpacity?(0.45) }
    @objc private func closeSelf() { onRequestClose?() }

    private func makeMenuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func setupHoverBar() {
        hoverBar.material = .hudWindow
        hoverBar.blendingMode = .withinWindow
        hoverBar.state = .active
        hoverBar.wantsLayer = true
        hoverBar.layer?.cornerRadius = 13
        hoverBar.layer?.cornerCurve = .continuous
        hoverBar.layer?.masksToBounds = true
        hoverBar.layer?.borderWidth = 0.75
        hoverBar.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        hoverBar.isHidden = true

        let copyBtn = makeMiniButton(symbol: "doc.on.doc", tooltip: L10n.string("pin.tooltip.copy"), action: #selector(copyToClipboard))
        let saveBtn = makeMiniButton(symbol: "square.and.arrow.down", tooltip: L10n.string("pin.tooltip.save"), action: #selector(saveAsPNG))
        let hangBtn = makeMiniButton(symbol: "hanger", tooltip: L10n.string("pin.menu.hang"), action: #selector(hangOnClothesline))
        let closeBtn = makeMiniButton(symbol: "xmark", tooltip: L10n.string("pin.tooltip.close"), action: #selector(closeSelf))
        self.copyButton = copyBtn
        self.saveButton = saveBtn
        self.hangButton = hangBtn
        self.closeButton = closeBtn

        copyBtn.frame = NSRect(x: 5, y: 2, width: 24, height: 22)
        saveBtn.frame = NSRect(x: 31, y: 2, width: 24, height: 22)
        hangBtn.frame = NSRect(x: 57, y: 2, width: 24, height: 22)

        hoverBar.addSubview(copyBtn)
        hoverBar.addSubview(saveBtn)
        hoverBar.addSubview(hangBtn)
        hoverBar.addSubview(closeBtn)
        addSubview(hoverBar)
    }

    public func refreshLocalization() {
        copyButton?.toolTip = L10n.string("pin.tooltip.copy")
        saveButton?.toolTip = L10n.string("pin.tooltip.save")
        hangButton?.toolTip = L10n.string("pin.menu.hang")
        hangButton?.setAccessibilityLabel(L10n.string("pin.menu.hang"))
        closeButton?.toolTip = L10n.string("pin.tooltip.close")
    }

    private func setupOpacityBar() {
        opacityBar.isHidden = true
        opacityBar.onValueChanged = { [weak self] alpha in
            self?.onRequestOpacity?(alpha)
        }
        opacityBar.onDraggingChanged = { [weak self] dragging in
            guard let self else { return }
            self.isSlidingOpacity = dragging
            self.updateControlsVisibility()
        }
        addSubview(opacityBar)
    }

    private func setupScaleBadge() {
        scaleLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        scaleLabel.textColor = .white
        scaleLabel.alignment = .center
        scaleLabel.drawsBackground = true
        scaleLabel.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 0.78)
        scaleLabel.wantsLayer = true
        scaleLabel.layer?.cornerRadius = 7
        scaleLabel.layer?.cornerCurve = .continuous
        scaleLabel.layer?.masksToBounds = true
        scaleLabel.isHidden = true
        addSubview(scaleLabel)
    }

    private func makeMiniButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
        let btn = NSButton()
        btn.isBordered = false
        btn.bezelStyle = .regularSquare
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.contentTintColor = .labelColor
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        return btn
    }
}
