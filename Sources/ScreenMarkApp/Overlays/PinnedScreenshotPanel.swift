import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import ScreenMarkCore

private struct ClosedPinnedEntry {
    let cgImage: CGImage
    let pngData: Data
    let frame: NSRect
    let alphaValue: CGFloat
}

@MainActor
public final class PinnedScreenshotManager {
    public private(set) var panels: [PinnedScreenshotPanel] = []
    private var closedHistory: [ClosedPinnedEntry] = []
    private let maxClosedHistory = 5

    public var onStateChanged: ((Int, Int) -> Void)?

    public init() {}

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
            onStatusMessage: onStatusMessage
        ) { [weak self] closedPanel in
            self?.recordAndRemove(closedPanel)
        }
        panels.append(panel)
        panel.orderFrontRegardless()
        panel.playLiftAppearanceAnimation()
        notifyChanged()
        return panel
    }

    @discardableResult
    public func restoreLastClosed(onStatusMessage: @escaping @MainActor (String) -> Void) -> Bool {
        guard let entry = closedHistory.popLast() else { return false }
        pin(
            cgImage: entry.cgImage,
            pngData: entry.pngData,
            atScreenRect: entry.frame,
            alphaValue: entry.alphaValue,
            onStatusMessage: onStatusMessage
        )
        return true
    }

    public func closeAll() {
        let copy = panels
        panels.removeAll()
        for panel in copy {
            closedHistory.append(ClosedPinnedEntry(
                cgImage: panel.pinnedView.cgImage,
                pngData: panel.pinnedView.pngData,
                frame: panel.frame,
                alphaValue: panel.alphaValue
            ))
            panel.orderOut(nil)
        }
        trimHistory()
        notifyChanged()
    }

    private func recordAndRemove(_ panel: PinnedScreenshotPanel) {
        closedHistory.append(ClosedPinnedEntry(
            cgImage: panel.pinnedView.cgImage,
            pngData: panel.pinnedView.pngData,
            frame: panel.frame,
            alphaValue: panel.alphaValue
        ))
        trimHistory()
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
        onStatusMessage: @escaping @MainActor (String) -> Void,
        onClose: @escaping @MainActor (PinnedScreenshotPanel) -> Void
    ) {
        self.baseImageSize = initialFrame.size
        self.onClose = onClose

        self.pinnedView = PinnedScreenshotContentView(
            frame: NSRect(origin: .zero, size: initialFrame.size),
            cgImage: cgImage,
            pngData: pngData,
            onStatusMessage: onStatusMessage
        )

        super.init(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        // Native macOS WindowServer compositor shadow automatically follows the rounded alpha shape!
        self.hasShadow = true
        self.alphaValue = initialAlpha
        self.isMovableByWindowBackground = false
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false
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

@MainActor
public final class PinnedScreenshotContentView: NSView {
    public let cgImage: CGImage
    public let pngData: Data
    private let onStatusMessage: @MainActor (String) -> Void

    public var onRequestClose: (() -> Void)?
    public var onRequestScaleDelta: ((CGFloat) -> Void)?
    public var onRequestResetScale: (() -> Void)?
    public var onRequestOpacity: ((CGFloat) -> Void)?

    private var isHovered = false
    private var isLifting = false
    private var trackingAreaRef: NSTrackingArea?
    private let hoverBar = HoverBarShieldView()
    private var copyButton: NSButton?
    private let scaleLabel = NSTextField(labelWithString: "")
    private var scaleFadeTask: Task<Void, Never>?
    private var copyResetTask: Task<Void, Never>?
    private var liftTask: Task<Void, Never>?

    public init(
        frame: NSRect,
        cgImage: CGImage,
        pngData: Data,
        onStatusMessage: @escaping @MainActor (String) -> Void
    ) {
        self.cgImage = cgImage
        self.pngData = pngData
        self.onStatusMessage = onStatusMessage
        super.init(frame: frame)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupHoverBar()
        setupScaleBadge()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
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
        let lblW: CGFloat = 52
        let lblH: CGFloat = 22
        scaleLabel.frame = NSRect(x: 10, y: 10, width: lblW, height: lblH)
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
        hoverBar.isHidden = false
        needsDisplay = true
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        hoverBar.isHidden = true
        needsDisplay = true
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        if event.clickCount >= 2 {
            onRequestClose?()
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
        menu.addItem(makeMenuItem("复制到剪贴板（⌘C）", action: #selector(copyToClipboard)))
        menu.addItem(makeMenuItem("保存为 PNG 文件…（⌘S）", action: #selector(saveAsPNG)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("还原 100% 原始尺寸（⌘0）", action: #selector(resetScale)))
        menu.addItem(makeMenuItem("不透明度：100%", action: #selector(setOpacity100)))
        menu.addItem(makeMenuItem("不透明度：75%", action: #selector(setOpacity75)))
        menu.addItem(makeMenuItem("不透明度：45%", action: #selector(setOpacity45)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("关闭此悬浮截图（双击 / Esc）", action: #selector(closeSelf)))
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
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        if let tiff = bitmap.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.writeObjects([item])
        flashCopyCheckmark()
        onStatusMessage("已重新复制悬浮截图到剪贴板")
    }

    private func flashCopyCheckmark() {
        guard let btn = copyButton else { return }
        btn.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "已复制")
        btn.contentTintColor = .systemGreen
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor [weak btn] in
            try? await Task.sleep(for: .seconds(1.1))
            guard !Task.isCancelled else { return }
            btn?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "复制到剪贴板")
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
                onStatusMessage("已保存截图：\(url.lastPathComponent)")
            } catch {
                onStatusMessage("保存失败：\(error.localizedDescription)")
            }
        }
    }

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

        let copyBtn = makeMiniButton(symbol: "doc.on.doc", tooltip: "复制到剪贴板（⌘C）", action: #selector(copyToClipboard))
        let saveBtn = makeMiniButton(symbol: "square.and.arrow.down", tooltip: "保存为 PNG（⌘S）", action: #selector(saveAsPNG))
        let closeBtn = makeMiniButton(symbol: "xmark", tooltip: "关闭悬浮截图（双击 / Esc）", action: #selector(closeSelf))
        self.copyButton = copyBtn

        copyBtn.frame = NSRect(x: 5, y: 2, width: 24, height: 22)
        saveBtn.frame = NSRect(x: 31, y: 2, width: 24, height: 22)
        closeBtn.frame = NSRect(x: 57, y: 2, width: 24, height: 22)

        hoverBar.addSubview(copyBtn)
        hoverBar.addSubview(saveBtn)
        hoverBar.addSubview(closeBtn)
        addSubview(hoverBar)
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
