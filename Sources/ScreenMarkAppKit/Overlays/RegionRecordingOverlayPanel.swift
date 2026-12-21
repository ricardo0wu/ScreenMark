import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore
import SwiftUI

public struct RegionRecordingSelectionConfig: Equatable, Sendable {
    public var audioConfig: RecordingAudioConfig
    public init(audioConfig: RecordingAudioConfig) {
        self.audioConfig = audioConfig
    }
}

public enum RegionRecordingSelectionOutcome {
    case start(screen: NSScreen, rect: Rect2D, config: RegionRecordingSelectionConfig)
    case cancel
}

@MainActor
public final class RegionRecordingSelectionController {
    private var panels: [RegionRecordingPanel] = []
    private var isActive = false
    private var onComplete: ((RegionRecordingSelectionOutcome) -> Void)?
    private var audioConfig: RecordingAudioConfig

    public init() {
        self.audioConfig = RecordingAudioConfig()
    }

    public func begin(
        audioConfig: RecordingAudioConfig,
        onComplete: @escaping @MainActor (RegionRecordingSelectionOutcome) -> Void
    ) {
        cancel(notify: false)
        self.audioConfig = audioConfig
        self.onComplete = onComplete
        self.isActive = true
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.set()

        let mousePt = NSEvent.mouseLocation
        var keyPanel: RegionRecordingPanel?
        for screen in NSScreen.screens {
            let panel = RegionRecordingPanel(
                screen: screen,
                audioConfig: audioConfig,
                onAudioConfigChanged: { [weak self] config in
                    self?.audioConfig = config
                },
                onStart: { [weak self] screen, rect, config in
                    self?.finish(.start(screen: screen, rect: rect, config: config))
                },
                onCancel: { [weak self] in
                    self?.finish(.cancel)
                },
                onSelectionStartedOnScreen: { [weak self] displayID in
                    self?.clearSelectionOnOtherScreens(except: displayID)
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
        }
    }

    public func cancel(notify: Bool = true) {
        guard isActive || !panels.isEmpty else { return }
        isActive = false
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
        let callback = onComplete
        onComplete = nil
        if notify { callback?(.cancel) }
    }

    private func finish(_ outcome: RegionRecordingSelectionOutcome) {
        guard isActive else { return }
        isActive = false
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
        let callback = onComplete
        onComplete = nil
        callback?(outcome)
    }

    private func clearSelectionOnOtherScreens(except displayID: CGDirectDisplayID) {
        for panel in panels where panel.displayID != displayID {
            panel.selectionView.resetSelection()
        }
    }
}

@MainActor
private final class RegionRecordingPanel: NSPanel {
    let displayID: CGDirectDisplayID
    let selectionView: RegionRecordingSelectionView

    init(
        screen: NSScreen,
        audioConfig: RecordingAudioConfig,
        onAudioConfigChanged: @escaping @MainActor (RecordingAudioConfig) -> Void,
        onStart: @escaping @MainActor (NSScreen, Rect2D, RegionRecordingSelectionConfig) -> Void,
        onCancel: @escaping @MainActor () -> Void,
        onSelectionStartedOnScreen: @escaping @MainActor (CGDirectDisplayID) -> Void
    ) {
        self.displayID = screen.displayID
        self.selectionView = RegionRecordingSelectionView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            screen: screen,
            audioConfig: audioConfig,
            onAudioConfigChanged: onAudioConfigChanged,
            onStart: onStart,
            onCancel: onCancel,
            onSelectionStartedOnScreen: onSelectionStartedOnScreen
        )
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = OverlayWindowLevel.regionCapture.windowLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        contentView = selectionView
    }

    override var canBecomeKey: Bool { true }
}

@MainActor
private final class RegionRecordingSelectionView: NSView {
    private let screen: NSScreen
    private var audioConfig: RecordingAudioConfig
    private let onAudioConfigChanged: @MainActor (RecordingAudioConfig) -> Void
    private let onStart: @MainActor (NSScreen, Rect2D, RegionRecordingSelectionConfig) -> Void
    private let onCancel: @MainActor () -> Void
    private let onSelectionStartedOnScreen: @MainActor (CGDirectDisplayID) -> Void

    private var selection = RegionSelectionSession()
    private var windowFrames: [Rect2D] = []
    private var toolbarHostingView: NSHostingView<RegionRecordingPreRecordToolbar>!

    init(
        frame: NSRect,
        screen: NSScreen,
        audioConfig: RecordingAudioConfig,
        onAudioConfigChanged: @escaping @MainActor (RecordingAudioConfig) -> Void,
        onStart: @escaping @MainActor (NSScreen, Rect2D, RegionRecordingSelectionConfig) -> Void,
        onCancel: @escaping @MainActor () -> Void,
        onSelectionStartedOnScreen: @escaping @MainActor (CGDirectDisplayID) -> Void
    ) {
        self.screen = screen
        self.audioConfig = audioConfig
        self.onAudioConfigChanged = onAudioConfigChanged
        self.onStart = onStart
        self.onCancel = onCancel
        self.onSelectionStartedOnScreen = onSelectionStartedOnScreen
        super.init(frame: frame)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.windowFrames = await ShareableWindowService.windowFrames(on: screen)
        }
        let toolbar = RegionRecordingPreRecordToolbar(
            audioConfig: audioConfig,
            dimensionText: "",
            onToggleSystemAudio: { [weak self] in self?.toggleSystemAudio() },
            onToggleMicrophone: { [weak self] in self?.toggleMicrophone() },
            onToggleCursor: { [weak self] in self?.toggleCursor() },
            onStart: { [weak self] in self?.startRecording() },
            onCancel: { [weak self] in self?.onCancel() }
        )
        let hosting = NSHostingView(rootView: toolbar)
        hosting.isHidden = true
        toolbarHostingView = hosting
        addSubview(hosting)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    func resetSelection() {
        selection = RegionSelectionSession()
        toolbarHostingView.isHidden = true
        needsDisplay = true
    }

    private var boundsRect: Rect2D {
        Rect2D(x: 0, y: 0, width: Double(bounds.width), height: Double(bounds.height))
    }

    private func toggleSystemAudio() {
        audioConfig.captureSystemAudio.toggle()
        onAudioConfigChanged(audioConfig)
        refreshToolbar()
    }

    private func toggleMicrophone() {
        audioConfig.captureMicrophone.toggle()
        onAudioConfigChanged(audioConfig)
        refreshToolbar()
    }

    private func toggleCursor() {
        audioConfig.showCursor.toggle()
        onAudioConfigChanged(audioConfig)
        refreshToolbar()
    }

    private func startRecording() {
        guard let rect = selection.rect, rect.width >= 4, rect.height >= 4 else { return }
        onStart(screen, rect, RegionRecordingSelectionConfig(audioConfig: audioConfig))
    }

    private func dimensionLabel(for rect: Rect2D) -> String {
        let layout = RecordingGeometry.layout(
            selectionRect: rect,
            displaySize: screen.frame.size,
            backingScaleFactor: screen.backingScaleFactor
        )
        let pts = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
        let px = "\(layout.pixelSize.width) × \(layout.pixelSize.height)"
        return L10n.format("recording.selection.dimensions", pts, px)
    }

    private func refreshToolbar() {
        guard let rect = selection.rect, selection.isAdjusting, rect.width >= 8, rect.height >= 8, !selection.isDragging else {
            toolbarHostingView.isHidden = true
            return
        }
        toolbarHostingView.rootView = RegionRecordingPreRecordToolbar(
            audioConfig: audioConfig,
            dimensionText: dimensionLabel(for: rect),
            onToggleSystemAudio: { [weak self] in self?.toggleSystemAudio() },
            onToggleMicrophone: { [weak self] in self?.toggleMicrophone() },
            onToggleCursor: { [weak self] in self?.toggleCursor() },
            onStart: { [weak self] in self?.startRecording() },
            onCancel: { [weak self] in self?.onCancel() }
        )
        toolbarHostingView.isHidden = false
        layoutToolbar(near: rect)
    }

    private func layoutToolbar(near rect: Rect2D) {
        toolbarHostingView.layoutSubtreeIfNeeded()
        let size = toolbarHostingView.fittingSize
        var x = CGFloat(rect.maxX) - size.width
        let y = CGFloat(rect.minY) - size.height - 10
        x = min(max(8, x), bounds.maxX - size.width - 8)
        toolbarHostingView.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = Point2D(convert(event.locationInWindow, from: nil))
        if let handle = selection.handle(at: pt) {
            selection.beginResize(handle)
            needsDisplay = true
            return
        }
        if let rect = selection.rect, selection.isAdjusting, rect.contains(pt) {
            selection.beginMove(at: pt)
            needsDisplay = true
            return
        }
        if let hover = WindowSnapEngine.windowContaining(pt, in: windowFrames) {
            selection.begin(at: Point2D(x: hover.midX, y: hover.midY))
            selection.endDrag()
            selection.setHoveredWindow(hover)
            needsDisplay = true
            refreshToolbar()
            return
        }
        onSelectionStartedOnScreen(screen.displayID)
        selection.begin(at: pt)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = Point2D(convert(event.locationInWindow, from: nil))
        selection.setHoveredWindow(WindowSnapEngine.windowContaining(pt, in: windowFrames))
        if selection.isDragging {
            selection.update(to: pt, in: boundsRect)
            needsDisplay = true
            refreshToolbar()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = Point2D(convert(event.locationInWindow, from: nil))
        if selection.isDragging {
            if let hover = selection.hoveredWindowRect, !selection.isAdjusting {
                selection.begin(at: Point2D(x: hover.minX, y: hover.minY))
                selection.update(to: Point2D(x: hover.maxX, y: hover.maxY), in: boundsRect)
            } else {
                selection.update(to: pt, in: boundsRect)
            }
            selection.endDrag()
            needsDisplay = true
            refreshToolbar()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = Point2D(convert(event.locationInWindow, from: nil))
        selection.setHoveredWindow(WindowSnapEngine.windowContaining(pt, in: windowFrames))
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel(); return }
        if event.keyCode == 49 {
            selection.isSpaceHeld = true
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { selection.isSpaceHeld = false }
        super.keyUp(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.42).cgColor)
        ctx.fill(bounds)
        if let rect = selection.rect {
            let hole = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
            ctx.clear(hole)
            ctx.setStrokeColor(NSColor.systemRed.cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(hole.insetBy(dx: -1, dy: -1))
        }
    }
}

private struct RegionRecordingPreRecordToolbar: View {
    let audioConfig: RecordingAudioConfig
    let dimensionText: String
    let onToggleSystemAudio: () -> Void
    let onToggleMicrophone: () -> Void
    let onToggleCursor: () -> Void
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(dimensionText)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.92))
            HStack(spacing: 6) {
                RecordingToggleChip(
                    title: L10n.string("recording.toggle.system_audio"),
                    isOn: audioConfig.captureSystemAudio,
                    action: onToggleSystemAudio
                )
                RecordingToggleChip(
                    title: L10n.string("recording.toggle.microphone"),
                    isOn: audioConfig.captureMicrophone,
                    action: onToggleMicrophone
                )
                RecordingToggleChip(
                    title: L10n.string("recording.toggle.cursor"),
                    isOn: audioConfig.showCursor,
                    action: onToggleCursor
                )
            }
            HStack(spacing: 8) {
                Button(action: onStart) {
                    Text(L10n.string("recording.action.start"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.red, in: Capsule())
                }
                .buttonStyle(.plain)
                Button(action: onCancel) {
                    Text(L10n.string("recording.action.cancel"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Color(white: 0.08, opacity: 0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
    }
}

private struct RecordingToggleChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(isOn ? Color.white : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}