import AppKit
import Foundation
import ScreenMarkCore
import SwiftUI

@MainActor
public final class RecordingHUDController {
    private var borderPanels: [RecordingBorderPanel] = []
    private var controlPanel: RecordingControlPanel?
    private var timerTask: Task<Void, Never>?
    private var clock = RecordingSessionClock()
    private var isPaused = false
    private var activeScreen: NSScreen?
    private var activeSelectionRect: Rect2D?
    private var onPause: (() -> Void)?
    private var onResume: (() -> Void)?
    private var onStop: (() -> Void)?
    private var onCancel: (() -> Void)?
    private var onRegionChanged: ((Rect2D) -> Void)?

    public init() {}

    public var controlWindowNumber: Int? {
        controlPanel?.windowNumber
    }

    public var borderWindowNumbers: Set<Int> {
        Set(borderPanels.map(\.windowNumber))
    }

    public func show(
        screen: NSScreen,
        selectionRect: Rect2D,
        onPause: @escaping () -> Void,
        onResume: @escaping () -> Void,
        onStop: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onRegionChanged: @escaping (Rect2D) -> Void
    ) {
        hide()
        self.onPause = onPause
        self.onResume = onResume
        self.onStop = onStop
        self.onCancel = onCancel
        self.onRegionChanged = onRegionChanged
        activeScreen = screen
        activeSelectionRect = selectionRect
        clock.start(at: ProcessInfo.processInfo.systemUptime)
        isPaused = false

        let panel = RecordingBorderPanel(screen: screen, selectionRect: selectionRect) { [weak self] newRect in
            self?.applySelectionRect(newRect)
        }
        panel.orderFrontRegardless()
        borderPanels = [panel]

        let control = RecordingControlPanel(
            elapsedProvider: { [weak self] in
                guard let self else { return 0 }
                return self.clock.elapsed(at: ProcessInfo.processInfo.systemUptime)
            },
            isPausedProvider: { [weak self] in self?.isPaused ?? false },
            onPause: { [weak self] in self?.onPause?() },
            onResume: { [weak self] in self?.onResume?() },
            onStop: { [weak self] in self?.onStop?() },
            onCancel: { [weak self] in self?.onCancel?() }
        )
        control.positionNear(rect: selectionRect, on: screen)
        control.orderFrontRegardless()
        controlPanel = control

        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                self?.controlPanel?.refreshTimer()
            }
        }
    }

    private func applySelectionRect(_ rect: Rect2D) {
        activeSelectionRect = rect
        if let screen = activeScreen {
            controlPanel?.positionNear(rect: rect, on: screen)
        }
        onRegionChanged?(rect)
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
        let now = ProcessInfo.processInfo.systemUptime
        if paused {
            clock.pause(at: now)
        } else {
            clock.resume(at: now)
        }
        controlPanel?.refreshTimer()
    }

    public func hide() {
        timerTask?.cancel()
        timerTask = nil
        for panel in borderPanels { panel.orderOut(nil) }
        borderPanels.removeAll()
        controlPanel?.orderOut(nil)
        controlPanel = nil
        activeScreen = nil
        activeSelectionRect = nil
        onPause = nil
        onResume = nil
        onStop = nil
        onCancel = nil
        onRegionChanged = nil
    }
}

@MainActor
private final class RecordingBorderPanel: NSPanel {
    private let borderView: RecordingBorderView

    init(screen: NSScreen, selectionRect: Rect2D, onMoved: @escaping (Rect2D) -> Void) {
        self.borderView = RecordingBorderView(
            screen: screen,
            selectionRect: selectionRect,
            onMoved: onMoved
        )
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = OverlayWindowLevel.regionRecordingHUD.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = borderView
    }
}

@MainActor
final class RecordingBorderView: NSView {
    private let screen: NSScreen
    private var selectionRect: Rect2D
    private let onMoved: (Rect2D) -> Void
    private var dragOrigin: NSPoint?
    private var rectAtDragStart: Rect2D?

    init(screen: NSScreen, selectionRect: Rect2D, onMoved: @escaping (Rect2D) -> Void) {
        self.screen = screen
        self.selectionRect = selectionRect
        self.onMoved = onMoved
        super.init(frame: screen.frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = RecordingBorderHitTest.hitTest(point: point, selectionRect: selectionRect) else {
            return nil
        }
        return hit ? self : nil
    }

    override func resetCursorRects() {
        discardCursorRects()
        let inner = selectionRectCGRect
        let outer = inner.insetBy(dx: -RecordingBorderHitTest.glowOutset, dy: -RecordingBorderHitTest.glowOutset)
        addCursorRect(outer, cursor: .openHand)
        addCursorRect(RecordingBorderHitTest.handleRect(for: inner), cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard RecordingBorderHitTest.hitTest(point: point, selectionRect: selectionRect) == true else { return }
        dragOrigin = point
        rectAtDragStart = selectionRect
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragOrigin, let originRect = rectAtDragStart else { return }
        let point = convert(event.locationInWindow, from: nil)
        let deltaX = Double(point.x - start.x)
        let deltaY = Double(point.y - start.y)
        let moved = RecordingGeometry.clampedMovedRect(
            original: originRect,
            deltaX: deltaX,
            deltaY: deltaY,
            displaySize: screen.frame.size
        )
        guard moved != selectionRect else { return }
        selectionRect = moved
        needsDisplay = true
        resetCursorRects()
        onMoved(moved)
    }

    override func mouseUp(with event: NSEvent) {
        dragOrigin = nil
        rectAtDragStart = nil
        NSCursor.pop()
    }

    private var selectionRectCGRect: CGRect {
        CGRect(x: selectionRect.x, y: selectionRect.y, width: selectionRect.width, height: selectionRect.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let inner = selectionRectCGRect
        let stroke = RecordingBorderHitTest.borderStrokeWidth
        let outer = inner.insetBy(dx: -stroke, dy: -stroke)
        let glow = inner.insetBy(dx: -RecordingBorderHitTest.glowOutset, dy: -RecordingBorderHitTest.glowOutset)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.saveGState()
        ctx.setFillColor(NSColor.systemRed.withAlphaComponent(0.14).cgColor)
        ctx.fill(glow)
        ctx.setBlendMode(.clear)
        ctx.fill(inner)
        ctx.restoreGState()

        ctx.setStrokeColor(NSColor.systemRed.cgColor)
        ctx.setLineWidth(stroke)
        ctx.stroke(outer)

        let handle = RecordingBorderHitTest.handleRect(for: inner)
        ctx.setFillColor(NSColor.systemRed.withAlphaComponent(0.55).cgColor)
        let path = CGPath(
            roundedRect: handle,
            cornerWidth: 4,
            cornerHeight: 4,
            transform: nil
        )
        ctx.addPath(path)
        ctx.fillPath()
    }
}

@MainActor
private final class RecordingControlPanel: NSPanel {
    private let model: RecordingControlModel
    private let hosting: NSHostingView<RecordingControlCapsuleView>

    init(
        elapsedProvider: @escaping () -> TimeInterval,
        isPausedProvider: @escaping () -> Bool,
        onPause: @escaping () -> Void,
        onResume: @escaping () -> Void,
        onStop: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.model = RecordingControlModel(
            elapsedProvider: elapsedProvider,
            isPausedProvider: isPausedProvider,
            onPause: onPause,
            onResume: onResume,
            onStop: onStop,
            onCancel: onCancel
        )
        let view = RecordingControlCapsuleView(model: model)
        self.hosting = NSHostingView(rootView: view)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = OverlayWindowLevel.recordingControls.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = false
        isMovableByWindowBackground = true
        hasShadow = true
        isReleasedWhenClosed = false
        hosting.frame = contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        contentView = hosting
    }

    func positionNear(rect: Rect2D, on screen: NSScreen) {
        layoutIfNeeded()
        let size = hosting.fittingSize
        let globalX = screen.frame.origin.x + rect.midX - size.width / 2
        let globalY = screen.frame.origin.y + rect.maxY + 12
        setFrame(NSRect(x: globalX, y: globalY, width: size.width, height: size.height), display: true)
    }

    func refreshTimer() {
        model.tick()
    }
}

@MainActor
private final class RecordingControlModel: ObservableObject {
    private let elapsedProvider: () -> TimeInterval
    private let isPausedProvider: () -> Bool
    let onPause: () -> Void
    let onResume: () -> Void
    let onStop: () -> Void
    let onCancel: () -> Void
    @Published var elapsedText = "00:00"
    @Published var isPaused = false

    init(
        elapsedProvider: @escaping () -> TimeInterval,
        isPausedProvider: @escaping () -> Bool,
        onPause: @escaping () -> Void,
        onResume: @escaping () -> Void,
        onStop: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.elapsedProvider = elapsedProvider
        self.isPausedProvider = isPausedProvider
        self.onPause = onPause
        self.onResume = onResume
        self.onStop = onStop
        self.onCancel = onCancel
        tick()
    }

    func tick() {
        isPaused = isPausedProvider()
        let elapsed = elapsedProvider()
        let total = Int(elapsed.rounded(.down))
        let m = total / 60
        let s = total % 60
        elapsedText = String(format: "%02d:%02d", m, s)
    }
}

private struct RecordingControlCapsuleView: View {
    @ObservedObject var model: RecordingControlModel

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.isPaused ? Color.orange : Color.red)
                .frame(width: 10, height: 10)
                .opacity(model.isPaused ? 1 : 0.85)
                .animation(model.isPaused ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: model.isPaused)
            Text(model.elapsedText)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
            Button(model.isPaused ? L10n.string("recording.hud.resume") : L10n.string("recording.hud.pause")) {
                model.isPaused ? model.onResume() : model.onPause()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            Button(L10n.string("recording.hud.stop")) { model.onStop() }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
            Button(L10n.string("recording.hud.discard")) { model.onCancel() }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(white: 0.08, opacity: 0.94), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.2)))
    }
}