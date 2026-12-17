import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore

@MainActor
public final class RegionCaptureController {
    private var panels: [RegionCapturePanel] = []
    private var isActive = false
    private var onCaptured: ((NSScreen, Rect2D) -> Void)?
    private var onCancelled: (() -> Void)?

    public init() {}

    public func begin(
        onCaptured: @escaping @MainActor (NSScreen, Rect2D) -> Void,
        onCancelled: @escaping @MainActor () -> Void
    ) {
        cancel(notify: false)
        self.onCaptured = onCaptured
        self.onCancelled = onCancelled
        self.isActive = true

        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.set()

        let mousePt = NSEvent.mouseLocation
        var keyPanel: RegionCapturePanel?

        for screen in NSScreen.screens {
            let panel = RegionCapturePanel(screen: screen) { [weak self] capturedScreen, rect in
                self?.finish(screen: capturedScreen, rect: rect)
            } onCancel: { [weak self] in
                self?.cancel(notify: true)
            }
            panel.orderFrontRegardless()
            panels.append(panel)
            if screen.frame.contains(mousePt) {
                keyPanel = panel
            }
        }

        if let target = keyPanel ?? panels.first {
            target.makeKeyAndOrderFront(nil)
            target.makeFirstResponder(target.selectionView)
            // Re-assert activation & crosshair on next runloop tick so global triggers from other apps
            // immediately deliver Esc/Space keyboard events and show the crosshair cursor.
            DispatchQueue.main.async { [weak target] in
                guard let target, target.isVisible else { return }
                target.makeKeyAndOrderFront(nil)
                target.makeFirstResponder(target.selectionView)
                NSCursor.crosshair.set()
            }
        }
    }

    public func cancel(notify: Bool = true) {
        guard isActive || !panels.isEmpty else { return }
        isActive = false
        for panel in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
        NSCursor.arrow.set()
        let callback = onCancelled
        onCaptured = nil
        onCancelled = nil
        if notify {
            callback?()
        }
    }

    private func finish(screen: NSScreen, rect: Rect2D) {
        guard isActive else { return }
        isActive = false
        for panel in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
        NSCursor.arrow.set()

        let callback = onCaptured
        onCaptured = nil
        onCancelled = nil

        // Wait briefly so WindowServer removes the dimmed overlay before ScreenCaptureKit captures
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(45))
            callback?(screen, rect)
        }
    }
}

@MainActor
private final class RegionCapturePanel: NSPanel {
    let selectionView: RegionCaptureView

    init(
        screen: NSScreen,
        onComplete: @escaping @MainActor (NSScreen, Rect2D) -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) {
        self.selectionView = RegionCaptureView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            screen: screen,
            onComplete: onComplete,
            onCancel: onCancel
        )
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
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

@MainActor
private final class RegionCaptureView: NSView {
    private let screen: NSScreen
    private let onComplete: @MainActor (NSScreen, Rect2D) -> Void
    private let onCancel: @MainActor () -> Void
    private var startPoint: Point2D?
    private var currentRect: Rect2D?
    private var isSpacePanning = false
    private var lastPanPoint: Point2D?
    private var trackingAreaRef: NSTrackingArea?

    init(
        frame: NSRect,
        screen: NSScreen,
        onComplete: @escaping @MainActor (NSScreen, Rect2D) -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) {
        self.screen = screen
        self.onComplete = onComplete
        self.onCancel = onCancel
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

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
        NSCursor.crosshair.set()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        CanvasRenderer.renderRegionCaptureOverlay(
            in: ctx,
            bounds: bounds,
            selectionRect: currentRect,
            scale: Double(screen.backingScaleFactor)
        )
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        let pt = Point2D(convert(event.locationInWindow, from: nil))
        startPoint = pt
        currentRect = Rect2D(from: pt, to: pt)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = startPoint else { return }
        let pt = Point2D(convert(event.locationInWindow, from: nil))

        if isSpacePanning {
            if let prev = lastPanPoint, let rect = currentRect {
                let dx = pt.x - prev.x
                let dy = pt.y - prev.y
                let newX = min(max(0, rect.x + dx), Double(bounds.width) - rect.width)
                let newY = min(max(0, rect.y + dy), Double(bounds.height) - rect.height)
                let actualDX = newX - rect.x
                let actualDY = newY - rect.y
                currentRect = Rect2D(x: newX, y: newY, width: rect.width, height: rect.height)
                startPoint = Point2D(x: start.x + actualDX, y: start.y + actualDY)
            }
            lastPanPoint = pt
            needsDisplay = true
            return
        }

        lastPanPoint = pt
        currentRect = Rect2D(from: start, to: pt)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = startPoint else { return }
        let pt = Point2D(convert(event.locationInWindow, from: nil))
        let finalRect = isSpacePanning ? (currentRect ?? Rect2D(from: start, to: pt)) : Rect2D(from: start, to: pt)
        startPoint = nil
        currentRect = nil
        isSpacePanning = false
        lastPanPoint = nil

        if finalRect.width >= 8 && finalRect.height >= 8 {
            onComplete(screen, finalRect)
        } else {
            onCancel()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onCancel()
        } else if event.keyCode == 49 { // Space: hold to pan selection rect while dragging
            isSpacePanning = true
            lastPanPoint = nil
        } else {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            isSpacePanning = false
            lastPanPoint = nil
        } else {
            super.keyUp(with: event)
        }
    }
}
