import AppKit
import Foundation
import QuartzCore
import ScreenMarkCore
import SwiftUI

@MainActor
public final class RecordingHUDController {
    private var borderPanels: [RecordingBorderPanel] = []
    private var dragHandlePanels: [RecordingDragHandlePanel] = []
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
    private var onRegionChanged: ((Rect2D, Bool) -> Void)?
    private var didUserMoveControlPanel = false
    private var isDraggingBorder = false
    private var dragLockedHandleOffset: CGPoint?

    public init() {}

    public var controlWindowNumber: Int? {
        controlPanel?.windowNumber
    }

    public var borderWindowNumbers: Set<Int> {
        Set(borderPanels.map(\.windowNumber))
    }

    public var dragHandleWindowNumbers: Set<Int> {
        Set(dragHandlePanels.map(\.windowNumber))
    }

    public var windowNumbers: Set<Int> {
        var nums = borderWindowNumbers
        nums.formUnion(dragHandleWindowNumbers)
        if let n = controlWindowNumber { nums.insert(n) }
        return nums
    }

    public func show(
        screen: NSScreen,
        selectionRect: Rect2D,
        onPause: @escaping () -> Void,
        onResume: @escaping () -> Void,
        onStop: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onRegionChanged: @escaping (Rect2D, Bool) -> Void
    ) {
        hide()
        didUserMoveControlPanel = false
        isDraggingBorder = false
        dragLockedHandleOffset = nil
        self.onPause = onPause
        self.onResume = onResume
        self.onStop = onStop
        self.onCancel = onCancel
        self.onRegionChanged = onRegionChanged
        activeScreen = screen
        activeSelectionRect = selectionRect
        clock.start(at: ProcessInfo.processInfo.systemUptime)
        isPaused = false

        let border = RecordingBorderPanel(screen: screen, selectionRect: selectionRect)
        border.orderFrontRegardless()
        borderPanels = [border]

        let handle = RecordingDragHandlePanel(
            screen: screen,
            selectionRect: selectionRect,
            onMoved: { [weak self] newRect in
                self?.applySelectionRect(newRect)
            },
            onDragBegin: { [weak self] in
                self?.beginBorderDrag()
            },
            onDragEnd: { [weak self] in
                self?.endBorderDrag()
            }
        )
        handle.orderFrontRegardless()
        dragHandlePanels = [handle]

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
        control.onUserMoved = { [weak self] in
            self?.didUserMoveControlPanel = true
        }
        controlPanel = control
        applyUnifiedLayout(screen: screen, selectionRect: selectionRect)
        control.orderFrontRegardless()

        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                self?.controlPanel?.refreshTimer()
            }
        }
    }

    private func beginBorderDrag() {
        guard let screen = activeScreen, let rect = activeSelectionRect,
              let handlePanel = dragHandlePanels.first else { return }
        isDraggingBorder = true
        let crop = RecordingHUDDragTracking.cropRectScreen(selectionRect: rect, screenFrame: screen.frame)
        let handleOrigin = handlePanel.frame.origin
        dragLockedHandleOffset = CGPoint(
            x: handleOrigin.x - crop.origin.x,
            y: handleOrigin.y - crop.origin.y
        )
    }

    private func endBorderDrag() {
        isDraggingBorder = false
        dragLockedHandleOffset = nil
        guard let screen = activeScreen, let rect = activeSelectionRect else { return }
        for panel in dragHandlePanels {
            panel.syncSelectionRect(rect)
        }
        applyUnifiedLayout(screen: screen, selectionRect: rect, syncControl: !didUserMoveControlPanel)
        onRegionChanged?(rect, true)
    }

    private func applySelectionRect(_ rect: Rect2D) {
        activeSelectionRect = rect
        guard let screen = activeScreen else { return }
        for panel in borderPanels {
            panel.updateSelectionRect(rect)
        }
        if isDraggingBorder, let offset = dragLockedHandleOffset {
            let crop = RecordingHUDDragTracking.cropRectScreen(selectionRect: rect, screenFrame: screen.frame)
            let handleSize = CGSize(
                width: RecordingBorderHitTest.dragHandleWidth,
                height: RecordingBorderHitTest.dragHandleHeight
            )
            let handleFrame = RecordingHUDDragTracking.dragHandleFrameWithLockedOffset(
                cropRectScreen: crop,
                lockedOffsetFromCropOrigin: offset,
                handleSize: handleSize,
                screenFrame: screen.frame
            )
            for panel in dragHandlePanels {
                panel.syncSelectionRect(rect)
                panel.setGlobalFrameOrigin(handleFrame.origin)
            }
        } else {
            for panel in dragHandlePanels {
                panel.updateSelectionRect(rect, on: screen)
            }
            applyUnifiedLayout(screen: screen, selectionRect: rect, syncControl: !didUserMoveControlPanel)
        }
        onRegionChanged?(rect, false)
    }

    private func applyUnifiedLayout(screen: NSScreen, selectionRect: Rect2D, syncControl: Bool = true) {
        let crop = CGRect(
            x: screen.frame.origin.x + selectionRect.x,
            y: screen.frame.origin.y + selectionRect.y,
            width: selectionRect.width,
            height: selectionRect.height
        )
        let dragSize = CGSize(
            width: RecordingBorderHitTest.dragHandleWidth,
            height: RecordingBorderHitTest.dragHandleHeight
        )
        let controlSize = controlPanel?.contentFittingSize ?? CGSize(width: 320, height: 52)
        let resolved = RecordingHUDLayout.resolveFrames(
            cropRectScreen: crop,
            dragHandleSize: dragSize,
            controlSize: controlSize,
            visibleFrame: screen.visibleFrame
        )
        for panel in dragHandlePanels {
            panel.setGlobalFrame(resolved.dragHandleFrame, disableAnimation: true)
        }
        if syncControl {
            controlPanel?.setLayoutFrame(resolved.controlFrame)
        }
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
        for panel in dragHandlePanels { panel.orderOut(nil) }
        dragHandlePanels.removeAll()
        controlPanel?.orderOut(nil)
        controlPanel = nil
        activeScreen = nil
        activeSelectionRect = nil
        didUserMoveControlPanel = false
        isDraggingBorder = false
        dragLockedHandleOffset = nil
        onPause = nil
        onResume = nil
        onStop = nil
        onCancel = nil
        onRegionChanged = nil
    }
}

@MainActor
final class RecordingBorderPanel: NSPanel {
    private let borderView: RecordingBorderView

    init(screen: NSScreen, selectionRect: Rect2D) {
        self.borderView = RecordingBorderView(screen: screen, selectionRect: selectionRect)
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
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = borderView
    }

    func updateSelectionRect(_ rect: Rect2D) {
        borderView.selectionRect = rect
        borderView.needsDisplay = true
    }
}

@MainActor
final class RecordingBorderView: NSView {
    fileprivate var selectionRect: Rect2D

    init(screen: NSScreen, selectionRect: Rect2D) {
        self.selectionRect = selectionRect
        super.init(frame: screen.frame)
    }

    required init?(coder: NSCoder) { fatalError() }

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
    }
}

@MainActor
final class RecordingDragHandlePanel: NSPanel {
    private let targetScreen: NSScreen
    private var selectionRect: Rect2D
    private let onMoved: (Rect2D) -> Void
    private let dragView: RecordingDragHandleView

    private let onDragBegin: () -> Void
    private let onDragEnd: () -> Void

    init(
        screen: NSScreen,
        selectionRect: Rect2D,
        onMoved: @escaping (Rect2D) -> Void,
        onDragBegin: @escaping () -> Void,
        onDragEnd: @escaping () -> Void
    ) {
        self.targetScreen = screen
        self.selectionRect = selectionRect
        self.onMoved = onMoved
        self.onDragBegin = onDragBegin
        self.onDragEnd = onDragEnd
        self.dragView = RecordingDragHandleView()
        let handleFrame = RecordingBorderHitTest.dragHandleFrame(selectionRect: selectionRect, on: screen)
        super.init(
            contentRect: handleFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = OverlayWindowLevel.regionRecordingHUD.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        dragView.frame = NSRect(origin: .zero, size: handleFrame.size)
        dragView.autoresizingMask = [.width, .height]
        dragView.displaySizeProvider = { [weak self] in
            self?.targetScreen.frame.size ?? screen.frame.size
        }
        dragView.onMoved = { [weak self] newRect in
            self?.commitMove(newRect)
        }
        dragView.onDragBegin = { [weak self] in
            self?.onDragBegin()
        }
        dragView.onDragEnd = { [weak self] in
            self?.onDragEnd()
        }
        dragView.selectionRectProvider = { [weak self] in self?.selectionRect ?? selectionRect }
        contentView = dragView
    }

    private func commitMove(_ rect: Rect2D) {
        selectionRect = rect
        onMoved(rect)
    }

    func syncSelectionRect(_ rect: Rect2D) {
        selectionRect = rect
    }

    func updateSelectionRect(_ rect: Rect2D, on screen: NSScreen) {
        selectionRect = rect
        let frame = RecordingBorderHitTest.dragHandleFrame(selectionRect: rect, on: screen)
        setGlobalFrame(frame, disableAnimation: true)
    }

    func setGlobalFrameOrigin(_ origin: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setFrameOrigin(origin)
        CATransaction.commit()
    }

    func setGlobalFrame(_ frame: CGRect, disableAnimation: Bool) {
        if disableAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            setFrame(frame, display: false)
            CATransaction.commit()
        } else {
            setFrame(frame, display: true)
        }
        dragView.needsDisplay = true
    }
}

@MainActor
final class RecordingDragHandleView: NSView {
    var selectionRectProvider: (() -> Rect2D)?
    var displaySizeProvider: (() -> CGSize)?
    var onMoved: ((Rect2D) -> Void)?
    var onDragBegin: (() -> Void)?
    var onDragEnd: (() -> Void)?
    private var dragStartMouseScreen: NSPoint?
    private var dragStartCropRect: Rect2D?

    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartMouseScreen = NSEvent.mouseLocation
        dragStartCropRect = selectionRectProvider?()
        onDragBegin?()
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartMouseScreen,
              let originRect = dragStartCropRect,
              let displaySize = displaySizeProvider?() else { return }
        let currentMouse = NSEvent.mouseLocation
        let newRect = RecordingHUDDragTracking.cropRectDuringDrag(
            dragStartMouseScreen: startMouse,
            dragStartCropRect: originRect,
            currentMouseScreen: currentMouse,
            displaySize: displaySize
        )
        let currentRect = selectionRectProvider?() ?? originRect
        guard newRect != currentRect else { return }
        onMoved?(newRect)
    }

    override func mouseUp(with event: NSEvent) {
        onDragEnd?()
        dragStartMouseScreen = nil
        dragStartCropRect = nil
        NSCursor.pop()
    }

    override func draw(_ dirtyRect: NSRect) {
        let bounds = bounds
        let capsule = bounds.insetBy(dx: 1, dy: 2)
        let path = NSBezierPath(roundedRect: capsule, xRadius: capsule.height * 0.5, yRadius: capsule.height * 0.5)
        NSColor.systemRed.withAlphaComponent(0.72).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.22).setStroke()
        path.lineWidth = 0.5
        path.stroke()

        let title = L10n.string("recording.hud.move")
        let grip = "⋮⋮"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let gripAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .bold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9)
        ]
        let gripSize = (grip as NSString).size(withAttributes: gripAttrs)
        let titleSize = (title as NSString).size(withAttributes: attrs)
        let spacing: CGFloat = 5
        let totalW = gripSize.width + spacing + titleSize.width
        var x = (bounds.width - totalW) * 0.5
        let y = (bounds.height - max(gripSize.height, titleSize.height)) * 0.5
        (grip as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: gripAttrs)
        x += gripSize.width + spacing
        (title as NSString).draw(at: NSPoint(x: x, y: y + 0.5), withAttributes: attrs)
    }
}

@MainActor
private final class RecordingControlPanel: NSPanel, NSWindowDelegate {
    private let model: RecordingControlModel
    private let hosting: NSHostingView<RecordingControlCapsuleView>
    var onUserMoved: (() -> Void)?
    private var layoutFrameUpdate = false

    var contentFittingSize: CGSize {
        layoutIfNeeded()
        return hosting.fittingSize
    }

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
        delegate = self
    }

    func setLayoutFrame(_ frame: CGRect) {
        layoutFrameUpdate = true
        setFrame(frame, display: true)
        layoutFrameUpdate = false
    }

    func windowDidMove(_ notification: Notification) {
        guard !layoutFrameUpdate else { return }
        onUserMoved?()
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

// MARK: - Recording completion toast

@MainActor
enum RecordingCompletionPanel {
    private static var session: RecordingCompletionPanelSession?

    static func show(for result: RecordingResult, onCopy: @escaping () -> Void) {
        session?.dismiss()
        let newSession = RecordingCompletionPanelSession()
        session = newSession
        newSession.show(for: result, onCopy: onCopy) {
            if session === newSession {
                session = nil
            }
        }
    }

    static func dismissForTesting() {
        session?.dismiss()
        session = nil
    }
}

@MainActor
private final class RecordingCompletionPanelSession {
    private var panel: NSPanel?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var autoDismissTask: Task<Void, Never>?

    func show(for result: RecordingResult, onCopy: @escaping () -> Void, onFullyDismissed: @escaping () -> Void) {
        let dismissPanel: () -> Void = { [weak self] in
            self?.dismiss()
            onFullyDismissed()
        }
        let view = RecordingCompletionView(
            result: result,
            onReveal: {
                NSWorkspace.shared.activateFileViewerSelecting([result.fileURL])
                dismissPanel()
            },
            onOpen: {
                NSWorkspace.shared.open(result.fileURL)
                dismissPanel()
            },
            onCopy: {
                onCopy()
                dismissPanel()
            },
            onDismiss: dismissPanel
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = OverlayWindowLevel.toast.windowLevel
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.contentView = hosting
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 80))
        }
        p.orderFrontRegardless()
        panel = p

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dismiss()
            onFullyDismissed()
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if RecordingBorderHitTest.shouldDismissCompletionPanel(eventWindow: event.window, completionPanel: panel) {
                self.dismiss()
                onFullyDismissed()
            }
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.dismiss()
                onFullyDismissed()
                return nil
            }
            return event
        }
        autoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.dismiss()
            onFullyDismissed()
        }
    }

    func dismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        panel?.orderOut(nil)
        panel = nil
    }

    deinit {
        // Monitors must be removed on main actor; dismiss() handles normal flow.
    }
}

private struct RecordingCompletionView: View {
    let result: RecordingResult
    let onReveal: () -> Void
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(L10n.string("recording.completion.title"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 8)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string("recording.completion.close"))
            }
            HStack(spacing: 8) {
                actionButton(L10n.string("recording.completion.reveal"), action: onReveal)
                actionButton(L10n.string("recording.completion.open"), action: onOpen)
                actionButton(L10n.string("recording.completion.copy_video"), action: onCopy)
            }
        }
        .padding(14)
        .background(Color(white: 0.08, opacity: 0.94), in: RoundedRectangle(cornerRadius: 12))
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.94), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}