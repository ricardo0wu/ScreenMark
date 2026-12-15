import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore

@MainActor
public final class PinnedScreenshotManager {
    public private(set) var panels: [PinnedScreenshotPanel] = []
    public var onCountChanged: ((Int) -> Void)?

    public init() {}

    public var count: Int { panels.count }

    @discardableResult
    public func pin(
        cgImage: CGImage,
        pngData: Data,
        atScreenRect screenRect: NSRect,
        onStatusMessage: @escaping @MainActor (String) -> Void
    ) -> PinnedScreenshotPanel {
        let panel = PinnedScreenshotPanel(
            cgImage: cgImage,
            pngData: pngData,
            initialFrame: screenRect,
            onStatusMessage: onStatusMessage
        ) { [weak self] closedPanel in
            self?.remove(closedPanel)
        }
        panels.append(panel)
        panel.orderFrontRegardless()
        onCountChanged?(panels.count)
        return panel
    }

    public func closeAll() {
        let copy = panels
        panels.removeAll()
        for panel in copy {
            panel.orderOut(nil)
        }
        onCountChanged?(0)
    }

    private func remove(_ panel: PinnedScreenshotPanel) {
        panel.orderOut(nil)
        panels.removeAll { $0 === panel }
        onCountChanged?(panels.count)
    }
}

@MainActor
public final class PinnedScreenshotPanel: NSPanel {
    public let pinnedView: PinnedScreenshotContentView
    private let baseSize: NSSize
    private var currentScale: CGFloat = 1.0
    private let onClose: @MainActor (PinnedScreenshotPanel) -> Void

    public init(
        cgImage: CGImage,
        pngData: Data,
        initialFrame: NSRect,
        onStatusMessage: @escaping @MainActor (String) -> Void,
        onClose: @escaping @MainActor (PinnedScreenshotPanel) -> Void
    ) {
        self.baseSize = initialFrame.size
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

        // Float above all normal applications & spaces while staying below active annotation overlay
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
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

    public func adjustScale(by delta: CGFloat) {
        setScale(currentScale + delta)
    }

    public func setScale(_ target: CGFloat) {
        let clamped = min(max(target, 0.30), 3.0)
        guard abs(clamped - currentScale) > 0.005 else { return }
        currentScale = clamped

        let newW = max(48, round(baseSize.width * clamped))
        let newH = max(48, round(baseSize.height * clamped))
        let oldCenter = NSPoint(x: frame.midX, y: frame.midY)
        let newFrame = NSRect(
            x: round(oldCenter.x - newW / 2.0),
            y: round(oldCenter.y - newH / 2.0),
            width: newW,
            height: newH
        )
        setFrame(newFrame, display: true)
        pinnedView.frame = NSRect(origin: .zero, size: newFrame.size)
        pinnedView.updateScaleBadge(clamped)
    }
}

@MainActor
public final class PinnedScreenshotContentView: NSView {
    private let cgImage: CGImage
    private let pngData: Data
    private let onStatusMessage: @MainActor (String) -> Void

    public var onRequestClose: (() -> Void)?
    public var onRequestScaleDelta: ((CGFloat) -> Void)?
    public var onRequestResetScale: (() -> Void)?
    public var onRequestOpacity: ((CGFloat) -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private let hoverBar = NSView()
    private let scaleLabel = NSTextField(labelWithString: "")
    private var scaleFadeTask: Task<Void, Never>?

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
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        setupHoverBar()
        setupScaleBadge()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
        let lblW: CGFloat = 54
        let lblH: CGFloat = 22
        scaleLabel.frame = NSRect(x: 8, y: 8, width: lblW, height: lblH)
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: bounds)

        // Crisp subtle futuristic cyan border so the pinned card is clearly distinguishable from underlying content
        let borderColor = isHovered
            ? RGBAColor(hex: 0x00E5FF, alpha: 0.95).cgColor
            : RGBAColor(hex: 0x00E5FF, alpha: 0.58).cgColor
        ctx.setStrokeColor(borderColor)
        ctx.setLineWidth(isHovered ? 3.0 : 2.0)
        ctx.stroke(bounds.insetBy(dx: 1.0, dy: 1.0))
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
        menu.addItem(makeMenuItem("还原 100% 原始尺寸", action: #selector(resetScale)))
        menu.addItem(makeMenuItem("不透明度：100%", action: #selector(setOpacity100)))
        menu.addItem(makeMenuItem("不透明度：75%", action: #selector(setOpacity75)))
        menu.addItem(makeMenuItem("不透明度：45%", action: #selector(setOpacity45)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("关闭此悬浮截图（Esc / 双击）", action: #selector(closeSelf)))
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onRequestClose?()
            return
        }
        if event.modifierFlags.contains(.command) {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if key == "c" {
                copyToClipboard()
                return
            }
            if key == "s" {
                saveAsPNG()
                return
            }
            if key == "w" {
                onRequestClose?()
                return
            }
            if key == "0" {
                onRequestResetScale?()
                return
            }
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
        onStatusMessage("已重新复制悬浮截图到剪贴板")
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

    @objc private func resetScale() {
        onRequestResetScale?()
    }

    @objc private func setOpacity100() { onRequestOpacity?(1.0) }
    @objc private func setOpacity75()  { onRequestOpacity?(0.75) }
    @objc private func setOpacity45()  { onRequestOpacity?(0.45) }

    @objc private func closeSelf() {
        onRequestClose?()
    }

    private func makeMenuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func setupHoverBar() {
        hoverBar.wantsLayer = true
        hoverBar.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.86).cgColor
        hoverBar.layer?.cornerRadius = 13
        hoverBar.layer?.borderWidth = 0.8
        hoverBar.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        hoverBar.isHidden = true

        let copyBtn = makeMiniButton(symbol: "doc.on.doc", tooltip: "复制到剪贴板", action: #selector(copyToClipboard))
        let saveBtn = makeMiniButton(symbol: "square.and.arrow.down", tooltip: "保存为 PNG", action: #selector(saveAsPNG))
        let closeBtn = makeMiniButton(symbol: "xmark", tooltip: "关闭悬浮截图", action: #selector(closeSelf))

        copyBtn.frame = NSRect(x: 5, y: 2, width: 24, height: 22)
        saveBtn.frame = NSRect(x: 31, y: 2, width: 24, height: 22)
        closeBtn.frame = NSRect(x: 57, y: 2, width: 24, height: 22)

        hoverBar.addSubview(copyBtn)
        hoverBar.addSubview(saveBtn)
        hoverBar.addSubview(closeBtn)
        addSubview(hoverBar)
    }

    private func setupScaleBadge() {
        scaleLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        scaleLabel.textColor = .white
        scaleLabel.alignment = .center
        scaleLabel.drawsBackground = true
        scaleLabel.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.84)
        scaleLabel.wantsLayer = true
        scaleLabel.layer?.cornerRadius = 6
        scaleLabel.layer?.masksToBounds = true
        scaleLabel.isHidden = true
        addSubview(scaleLabel)
    }

    private func makeMiniButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
        let btn = NSButton()
        btn.isBordered = false
        btn.bezelStyle = .regularSquare
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.contentTintColor = .white
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        return btn
    }
}
