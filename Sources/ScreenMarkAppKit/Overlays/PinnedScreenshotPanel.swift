import AppKit
import CoreGraphics
import Foundation
import ImageIO
import QuartzCore
import ScreenMarkCore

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
    private let baseImageSize: NSSize
    private var currentScale: CGFloat = 1.0
    private let onClose: @MainActor (PinnedScreenshotPanel) -> Void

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
    public let cgImage: CGImage
    public let pngData: Data
    private let pasteboard: any PasteboardWriting
    private let onStatusMessage: @MainActor (String) -> Void

    public var onRequestClose: (() -> Void)?
    public var onRequestReannotate: (() -> Void)?
    public var onRequestOCR: (() -> Void)?
    public var onRequestToggleClickThrough: (() -> Void)?
    public var onRequestScaleDelta: ((CGFloat) -> Void)?
    public var onRequestResetScale: (() -> Void)?
    public var onRequestOpacity: ((CGFloat) -> Void)?

    public private(set) var isClickThroughEnabled = false

    private var isHovered = false
    private var isSlidingOpacity = false
    private var isLifting = false
    private var trackingAreaRef: NSTrackingArea?
    private let hoverBar = HoverBarShieldView()
    private let opacityBar = SlimOpacityBarView()
    private var copyButton: NSButton?
    private var saveButton: NSButton?
    private var closeButton: NSButton?
    private let scaleLabel = NSTextField(labelWithString: "")
    private nonisolated(unsafe) var scaleFadeTask: Task<Void, Never>?
    private nonisolated(unsafe) var copyResetTask: Task<Void, Never>?
    private nonisolated(unsafe) var liftTask: Task<Void, Never>?

    public init(
        frame: NSRect,
        cgImage: CGImage,
        pngData: Data,
        pasteboard: any PasteboardWriting = LivePasteboardWriter(),
        onStatusMessage: @escaping @MainActor (String) -> Void
    ) {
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
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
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
        let show = isHovered || isSlidingOpacity
        hoverBar.isHidden = !show
        let hasRoomForSlider = bounds.width >= 96 && bounds.height >= 48
        opacityBar.isHidden = !(show && hasRoomForSlider)
    }

    public override func layout() {
        super.layout()
        let barW: CGFloat = 86
        let barH: CGFloat = 26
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
        ctx.draw(cgImage, in: rect)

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

    public override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateControlsVisibility()
        needsDisplay = true
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateControlsVisibility()
        needsDisplay = true
    }

    public func setClickThroughEnabled(_ enabled: Bool) {
        isClickThroughEnabled = enabled
        window?.ignoresMouseEvents = enabled
        onStatusMessage(enabled ? L10n.string("pin.status.click_through_on") : L10n.string("pin.status.click_through_off"))
    }

    public override func mouseDown(with event: NSEvent) {
        if isClickThroughEnabled { return }
        window?.makeKey()
        window?.makeFirstResponder(self)
        if event.clickCount >= 2 {
            onRequestReannotate?()
            return
        }
        window?.performDrag(with: event)
    }

    public override func scrollWheel(with event: NSEvent) {
        let rawDelta = event.scrollingDeltaY
        guard abs(rawDelta) > 0.1 else { return }
        let step: CGFloat = event.hasPreciseScrollingDeltas ? (rawDelta * 0.0045) : (rawDelta * 0.05)
        onRequestScaleDelta?(step)
    }

    public override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(L10n.string("pin.menu.copy"), action: #selector(copyToClipboard)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.save_png"), action: #selector(saveAsPNG)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.ocr"), action: #selector(runOCR)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.reannotate"), action: #selector(reannotate)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.click_through"), action: #selector(toggleClickThrough)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(L10n.string("pin.menu.reset_scale"), action: #selector(resetScale)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.opacity_100"), action: #selector(setOpacity100)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.opacity_75"), action: #selector(setOpacity75)))
        menu.addItem(makeMenuItem(L10n.string("pin.menu.opacity_45"), action: #selector(setOpacity45)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(L10n.string("pin.menu.close"), action: #selector(closeSelf)))
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    public override func keyDown(with event: NSEvent) {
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

    @objc private func saveAsPNG() {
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
    @objc private func reannotate() { onRequestReannotate?() }
    @objc private func toggleClickThrough() { onRequestToggleClickThrough?() }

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
        let closeBtn = makeMiniButton(symbol: "xmark", tooltip: L10n.string("pin.tooltip.close"), action: #selector(closeSelf))
        self.copyButton = copyBtn
        self.saveButton = saveBtn
        self.closeButton = closeBtn

        copyBtn.frame = NSRect(x: 5, y: 2, width: 24, height: 22)
        saveBtn.frame = NSRect(x: 31, y: 2, width: 24, height: 22)
        closeBtn.frame = NSRect(x: 57, y: 2, width: 24, height: 22)

        hoverBar.addSubview(copyBtn)
        hoverBar.addSubview(saveBtn)
        hoverBar.addSubview(closeBtn)
        addSubview(hoverBar)
    }

    public func refreshLocalization() {
        copyButton?.toolTip = L10n.string("pin.tooltip.copy")
        saveButton?.toolTip = L10n.string("pin.tooltip.save")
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
