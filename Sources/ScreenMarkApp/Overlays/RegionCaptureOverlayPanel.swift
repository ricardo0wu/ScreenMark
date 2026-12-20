import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore
import SwiftUI

public enum RegionCaptureAction {
    case copy(screen: NSScreen, rect: Rect2D, snapshot: CGImage, items: [AnnotationItem])
    case pin(screen: NSScreen, rect: Rect2D, snapshot: CGImage, items: [AnnotationItem])
    case save(screen: NSScreen, rect: Rect2D, snapshot: CGImage, items: [AnnotationItem])
    case ocr(screen: NSScreen, rect: Rect2D, snapshot: CGImage)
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

// MARK: - Toolbar State & SwiftUI HUD

private enum RegionEditTool: String, CaseIterable, Identifiable {
    case rectangle
    case circle
    case line
    case arrow
    case freehand
    case mosaic
    case text

    var id: String { rawValue }

    var sfSymbol: String {
        switch self {
        case .rectangle: return "rectangle"
        case .circle: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .freehand: return "pencil.tip"
        case .mosaic: return "squareshape.split.2x2"
        case .text: return "textformat"
        }
    }

    var tooltip: String {
        switch self {
        case .rectangle: return L10n.string("region.tool.rectangle")
        case .circle: return L10n.string("region.tool.circle")
        case .line: return L10n.string("region.tool.line")
        case .arrow: return L10n.string("region.tool.arrow")
        case .freehand: return L10n.string("region.tool.freehand")
        case .mosaic: return L10n.string("region.tool.mosaic")
        case .text: return L10n.string("region.tool.text")
        }
    }
}

private enum MosaicDrawMode: String, CaseIterable {
    case brush
    case block
}

@MainActor
private final class RegionToolbarModel: ObservableObject {
    @Published var activeTool: RegionEditTool? = nil
    @Published var selectedColorIndex: Int
    @Published var strokeSizeTier: Int = 1 // 0: thin, 1: medium, 2: thick
    @Published var mosaicMode: MosaicDrawMode = .brush
    @Published var mosaicPixelTier: Int = 1 // 0: 8pt, 1: 12pt, 2: 18pt
    @Published var canUndo: Bool = false
    @Published var isVisible: Bool = false

    let colors: [RGBAColor]

    var activeColor: RGBAColor {
        guard !colors.isEmpty else { return .presentifyRed }
        let idx = min(max(selectedColorIndex, 0), colors.count - 1)
        return colors[idx]
    }

    var currentLineWidth: Double {
        switch strokeSizeTier {
        case 0: return 2.5
        case 2: return 7.5
        default: return 4.5
        }
    }

    var currentFontSize: Double {
        switch strokeSizeTier {
        case 0: return 18.0
        case 2: return 32.0
        default: return 24.0
        }
    }

    var currentMosaicBrushWidth: Double {
        switch mosaicPixelTier {
        case 0: return 18.0
        case 2: return 34.0
        default: return 26.0
        }
    }

    var currentMosaicPixelSize: Double {
        switch mosaicPixelTier {
        case 0: return 8.0
        case 2: return 18.0
        default: return 12.0
        }
    }

    init(settings: AppSettings) {
        self.colors = settings.favoriteColors.isEmpty ? AppSettings().favoriteColors : settings.favoriteColors
        self.selectedColorIndex = settings.selectedColorIndex
    }
}

private struct RegionCaptureToolbarView: View {
    @ObservedObject var model: RegionToolbarModel
    let onSelectTool: (RegionEditTool) -> Void
    let onUndo: () -> Void
    let onPin: () -> Void
    let onOCR: () -> Void
    let onCancel: () -> Void
    let onSave: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            // Main floating dark glass bar matching reference UX
            HStack(spacing: 4) {
                ForEach(RegionEditTool.allCases) { tool in
                    RegionBarIconButton(
                        systemName: tool.sfSymbol,
                        helpText: tool.tooltip,
                        isSelected: model.activeTool == tool,
                        tint: model.activeTool == tool ? Color(hex: 0x38B6FF) : .white
                    ) {
                        onSelectTool(tool)
                    }
                }

                Divider()
                    .frame(height: 18)
                    .overlay(Color.white.opacity(0.22))
                    .padding(.horizontal, 2)

                RegionBarIconButton(
                    systemName: "arrow.uturn.backward",
                    helpText: L10n.string("region.bar.undo"),
                    isSelected: false,
                    disabled: !model.canUndo,
                    tint: .white
                ) {
                    onUndo()
                }

                RegionBarIconButton(
                    systemName: "pin",
                    helpText: L10n.string("region.bar.pin"),
                    isSelected: false,
                    tint: .white
                ) {
                    onPin()
                }

                // Crisp OCR badge button
                Button(action: onOCR) {
                    Text("OCR")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(white: 0.10))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(L10n.string("region.bar.ocr"))
                .padding(.horizontal, 2)

                Divider()
                    .frame(height: 18)
                    .overlay(Color.white.opacity(0.22))
                    .padding(.horizontal, 2)

                RegionBarIconButton(
                    systemName: "xmark",
                    helpText: L10n.string("region.bar.cancel"),
                    isSelected: false,
                    tint: Color.white.opacity(0.88)
                ) {
                    onCancel()
                }

                RegionBarIconButton(
                    systemName: "arrow.down.to.line",
                    helpText: L10n.string("region.bar.save"),
                    isSelected: false,
                    tint: .white
                ) {
                    onSave()
                }

                RegionBarIconButton(
                    systemName: "checkmark",
                    helpText: L10n.string("region.bar.confirm"),
                    isSelected: false,
                    tint: Color(hex: 0x4CD964)
                ) {
                    onConfirm()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(white: 0.12, opacity: 0.90), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.9)
            )
            .shadow(color: .black.opacity(0.38), radius: 12, y: 4)

            // Secondary tool options sub-bar (only shown while an annotation tool is selected)
            if let tool = model.activeTool {
                HStack(spacing: 8) {
                    if tool == .mosaic {
                        HStack(spacing: 4) {
                            subPill(L10n.string("region.mosaic.brush"), active: model.mosaicMode == .brush) {
                                model.mosaicMode = .brush
                            }
                            subPill(L10n.string("region.mosaic.block"), active: model.mosaicMode == .block) {
                                model.mosaicMode = .block
                            }
                        }
                        Divider().frame(height: 14).overlay(Color.white.opacity(0.2))
                        HStack(spacing: 4) {
                            Text(L10n.string("region.mosaic.grain"))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.75))
                            subPill(L10n.string("region.mosaic.fine"), active: model.mosaicPixelTier == 0) { model.mosaicPixelTier = 0 }
                            subPill(L10n.string("region.mosaic.medium"), active: model.mosaicPixelTier == 1) { model.mosaicPixelTier = 1 }
                            subPill(L10n.string("region.mosaic.coarse"), active: model.mosaicPixelTier == 2) { model.mosaicPixelTier = 2 }
                        }
                    } else {
                        HStack(spacing: 6) {
                            ForEach(0..<3, id: \.self) { tier in
                                let dotSize: CGFloat = tier == 0 ? 5.5 : (tier == 1 ? 8.5 : 11.5)
                                Button {
                                    model.strokeSizeTier = tier
                                } label: {
                                    Circle()
                                        .fill(model.strokeSizeTier == tier ? Color(hex: 0x38B6FF) : Color.white.opacity(0.65))
                                        .frame(width: dotSize, height: dotSize)
                                        .frame(width: 20, height: 20)
                                        .background(
                                            Circle().fill(model.strokeSizeTier == tier ? Color.white.opacity(0.16) : Color.clear)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Divider().frame(height: 14).overlay(Color.white.opacity(0.2))
                        HStack(spacing: 5) {
                            ForEach(Array(model.colors.enumerated()), id: \.offset) { idx, rgba in
                                let selected = model.selectedColorIndex == idx
                                Button {
                                    model.selectedColorIndex = idx
                                } label: {
                                    Circle()
                                        .fill(rgba.swiftUIColor)
                                        .frame(width: 15, height: 15)
                                        .overlay(
                                            Circle().strokeBorder(selected ? Color.white : Color.white.opacity(0.25), lineWidth: selected ? 2.2 : 0.8)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(white: 0.12, opacity: 0.90), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
            }
        }
        .fixedSize()
    }

    private func subPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? .white : .white.opacity(0.75))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(active ? Color(hex: 0x38B6FF).opacity(0.78) : Color.white.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }
}

private struct RegionBarIconButton: View {
    let systemName: String
    let helpText: String
    let isSelected: Bool
    var disabled: Bool = false
    let tint: Color
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(disabled ? Color.white.opacity(0.30) : tint)
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isSelected
                                ? Color(hex: 0x38B6FF).opacity(0.24)
                                : (isHovered && !disabled ? Color.white.opacity(0.14) : Color.clear)
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(helpText)
        .onHover { isHovered = $0 }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

// MARK: - Interactive Region Capture Canvas View

@MainActor
private final class RegionCaptureView: NSView, NSTextFieldDelegate {
    private enum DragOperation {
        case creating(anchor: Point2D)
        case movingSelection(startMouse: Point2D, originalRect: Rect2D)
        case resizing(handle: ResizeHandle, startMouse: Point2D, originalRect: Rect2D)
        case drawingAnnotation(start: Point2D, points: [Point2D])
    }

    private enum ResizeHandle {
        case topLeft, topRight, bottomLeft, bottomRight
        case top, bottom, left, right
    }

    private let screen: NSScreen
    private let snapshot: CGImage
    private let settings: AppSettings
    private let onAction: @MainActor (RegionCaptureAction) -> Void
    private let onCancel: @MainActor () -> Void
    private let onSelectionStartedOnScreen: @MainActor (CGDirectDisplayID) -> Void

    private var selectionRect: Rect2D?
    private var isAdjusting: Bool = false
    private var dragOp: DragOperation?
    private var isSpacePanning = false
    private var lastPanPoint: Point2D?

    private var document = AnnotationDocument()
    private var draftItem: AnnotationItem?
    private let mosaicCache = MosaicPixelCache()

    private let toolbarModel: RegionToolbarModel
    private var toolbarHostingView: NSHostingView<RegionCaptureToolbarView>!
    private var trackingAreaRef: NSTrackingArea?

    // Inline text editor inside region capture
    private var activeTextContainer: NSView?
    private var activeTextField: NSTextField?
    private var activeTextOrigin: Point2D?
    private var activeTextFontSize: Double = 24.0
    private var activeTextStyle: StrokeColorStyle = .solid(.presentifyRed)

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

        // Precompute default medium mosaic image once for instant 60fps painting
        mosaicCache.setSource(snapshot)
        mosaicCache.prewarm(pixelSize: 12.0, canvasWidth: max(1.0, frame.width))

        let toolbarView = RegionCaptureToolbarView(
            model: toolbarModel,
            onSelectTool: { [weak self] tool in self?.toggleTool(tool) },
            onUndo: { [weak self] in self?.undoRegionAnnotation() },
            onPin: { [weak self] in self?.triggerAction(.pin) },
            onOCR: { [weak self] in self?.triggerAction(.ocr) },
            onCancel: { [weak self] in self?.onCancel() },
            onSave: { [weak self] in self?.triggerAction(.save) },
            onConfirm: { [weak self] in self?.triggerAction(.copy) }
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

    func resetSelection() {
        commitActiveTextIfNeeded()
        selectionRect = nil
        isAdjusting = false
        dragOp = nil
        document.clear()
        draftItem = nil
        toolbarModel.activeTool = nil
        toolbarModel.canUndo = false
        toolbarModel.isVisible = false
        toolbarHostingView.isHidden = true
        needsDisplay = true
    }

    private func toggleTool(_ tool: RegionEditTool) {
        commitActiveTextIfNeeded()
        if toolbarModel.activeTool == tool {
            toolbarModel.activeTool = nil
        } else {
            toolbarModel.activeTool = tool
            if tool == .mosaic {
                ensurePixelatedCache(pixelSize: toolbarModel.currentMosaicPixelSize)
            }
        }
        layoutToolbar()
        updateCursorForCurrentMouse()
        window?.makeFirstResponder(self)
    }

    private func ensurePixelatedCache(pixelSize: Double) {
        mosaicCache.prewarm(pixelSize: pixelSize, canvasWidth: max(1.0, bounds.width))
    }

    private func undoRegionAnnotation() {
        commitActiveTextIfNeeded()
        if document.undo() {
            toolbarModel.canUndo = document.canUndo
            needsDisplay = true
        }
    }

    private enum ActionKind { case copy, pin, save, ocr }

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
        case .ocr:
            onAction(.ocr(screen: screen, rect: rect, snapshot: snapshot))
        }
    }

    private func layoutToolbar() {
        guard isAdjusting, let sel = selectionRect, sel.width >= 8, sel.height >= 8 else {
            toolbarHostingView.isHidden = true
            toolbarModel.isVisible = false
            return
        }
        // Hide momentarily while actively creating/moving/resizing the selection box so it stays out of the way
        if case .creating = dragOp { toolbarHostingView.isHidden = true; return }
        if case .movingSelection = dragOp { toolbarHostingView.isHidden = true; return }
        if case .resizing = dragOp { toolbarHostingView.isHidden = true; return }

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

        // Prefer directly below selection box; flip above if near bottom edge; place inside bottom if selection fills screen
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
        updateCursor(at: pt)
    }

    private func updateCursorForCurrentMouse() {
        guard let win = window else { return }
        let pt = Point2D(convert(win.mouseLocationOutsideOfEventStream, from: nil))
        updateCursor(at: pt)
    }

    private func updateCursor(at pt: Point2D) {
        if !toolbarHostingView.isHidden && toolbarHostingView.frame.contains(pt.cgPoint) {
            NSCursor.arrow.set()
            return
        }
        guard isAdjusting, let sel = selectionRect else {
            NSCursor.crosshair.set()
            return
        }
        if let tool = toolbarModel.activeTool {
            if tool == .text && sel.contains(pt) {
                NSCursor.iBeam.set()
            } else {
                NSCursor.crosshair.set()
            }
            return
        }
        if let handle = hitTestHandle(at: pt, in: sel) {
            switch handle {
            case .left, .right:
                NSCursor.resizeLeftRight.set()
            case .top, .bottom:
                NSCursor.resizeUpDown.set()
            case .topLeft, .topRight, .bottomLeft, .bottomRight:
                NSCursor.crosshair.set()
            }
            return
        }
        if sel.contains(pt) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    private func hitTestHandle(at pt: Point2D, in rect: Rect2D) -> ResizeHandle? {
        let cornerTol = 12.0
        let edgeTol = 9.0
        if pt.distance(to: Point2D(x: rect.minX, y: rect.maxY)) <= cornerTol { return .topLeft }
        if pt.distance(to: Point2D(x: rect.maxX, y: rect.maxY)) <= cornerTol { return .topRight }
        if pt.distance(to: Point2D(x: rect.minX, y: rect.minY)) <= cornerTol { return .bottomLeft }
        if pt.distance(to: Point2D(x: rect.maxX, y: rect.minY)) <= cornerTol { return .bottomRight }

        if abs(pt.x - rect.minX) <= edgeTol && pt.y >= rect.minY - edgeTol && pt.y <= rect.maxY + edgeTol { return .left }
        if abs(pt.x - rect.maxX) <= edgeTol && pt.y >= rect.minY - edgeTol && pt.y <= rect.maxY + edgeTol { return .right }
        if abs(pt.y - rect.maxY) <= edgeTol && pt.x >= rect.minX - edgeTol && pt.x <= rect.maxX + edgeTol { return .top }
        if abs(pt.y - rect.minY) <= edgeTol && pt.x >= rect.minX - edgeTol && pt.x <= rect.maxX + edgeTol { return .bottom }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Frozen crisp Retina display snapshot
        ctx.draw(snapshot, in: bounds)

        // 2. Render in-capture annotations (clipped to selectionRect so drawing stays clean inside selection)
        if let sel = selectionRect, (!document.isEmpty || draftItem != nil) {
            ctx.saveGState()
            ctx.clip(to: sel.cgRect)
            CanvasRenderer.renderAnnotations(
                in: ctx,
                items: document.items,
                draftItem: draftItem,
                selectionRect: nil,
                settings: settings,
                now: Date().timeIntervalSinceReferenceDate,
                mosaicSourceImage: snapshot,
                mosaicCache: mosaicCache,
                canvasBounds: bounds
            )
            ctx.restoreGState()
        }

        // 3. Dimmed surround + crisp blue selection border + L-brackets + live dimensions pill
        CanvasRenderer.renderRegionCaptureOverlay(
            in: ctx,
            bounds: bounds,
            selectionRect: selectionRect,
            scale: Double(screen.backingScaleFactor),
            isAdjusting: isAdjusting
        )
    }

    // MARK: - Mouse Input

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        let pt = Point2D(convert(event.locationInWindow, from: nil))

        // Let SwiftUI toolbar handle its own clicks
        if !toolbarHostingView.isHidden && toolbarHostingView.frame.contains(pt.cgPoint) {
            return
        }

        // If an inline text field is open and user clicked outside it, commit it and return immediately
        if let container = activeTextContainer, !container.frame.contains(pt.cgPoint) {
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

        // Phase 2 with an active annotation tool: draw inside selection
        if isAdjusting, let tool = toolbarModel.activeTool, let sel = selectionRect {
            if sel.contains(pt) {
                if tool == .text {
                    openInlineText(at: pt)
                    return
                }
                if tool == .mosaic {
                    ensurePixelatedCache(pixelSize: toolbarModel.currentMosaicPixelSize)
                }
                dragOp = .drawingAnnotation(start: pt, points: [pt])
                updateAnnotationDraft(to: pt, modifierFlags: event.modifierFlags)
                needsDisplay = true
                return
            }
            // Clicking a resize handle even while a tool is active lets you adjust selection edges seamlessly!
            if let handle = hitTestHandle(at: pt, in: sel) {
                dragOp = .resizing(handle: handle, startMouse: pt, originalRect: sel)
                layoutToolbar()
                return
            }
            return
        }

        // Phase 2 without active tool: resize handle, move interior, or start a brand-new selection outside
        if isAdjusting, let sel = selectionRect {
            if let handle = hitTestHandle(at: pt, in: sel) {
                dragOp = .resizing(handle: handle, startMouse: pt, originalRect: sel)
                layoutToolbar()
                return
            }
            if sel.contains(pt) {
                NSCursor.closedHand.set()
                dragOp = .movingSelection(startMouse: pt, originalRect: sel)
                layoutToolbar()
                return
            }
            // Clicked outside existing selection -> start fresh selection
            document.clear()
            toolbarModel.canUndo = false
        }

        // Phase 1: creating new selection
        onSelectionStartedOnScreen(screen.displayID)
        isAdjusting = false
        selectionRect = Rect2D(from: pt, to: pt)
        dragOp = .creating(anchor: pt)
        layoutToolbar()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let op = dragOp else { return }
        let rawPt = Point2D(convert(event.locationInWindow, from: nil))
        let pt = Point2D(
            x: min(max(0, rawPt.x), Double(bounds.width)),
            y: min(max(0, rawPt.y), Double(bounds.height))
        )

        switch op {
        case .creating(var anchor):
            if isSpacePanning {
                if let prev = lastPanPoint, let rect = selectionRect {
                    let dx = pt.x - prev.x
                    let dy = pt.y - prev.y
                    let newX = min(max(0, rect.x + dx), Double(bounds.width) - rect.width)
                    let newY = min(max(0, rect.y + dy), Double(bounds.height) - rect.height)
                    anchor = Point2D(x: anchor.x + (newX - rect.x), y: anchor.y + (newY - rect.y))
                    selectionRect = Rect2D(x: newX, y: newY, width: rect.width, height: rect.height)
                    dragOp = .creating(anchor: anchor)
                }
                lastPanPoint = pt
                needsDisplay = true
                return
            }
            lastPanPoint = pt
            selectionRect = Rect2D(from: anchor, to: pt)
            needsDisplay = true

        case .movingSelection(let startMouse, let original):
            let dx = pt.x - startMouse.x
            let dy = pt.y - startMouse.y
            let newX = min(max(0, original.x + dx), Double(bounds.width) - original.width)
            let newY = min(max(0, original.y + dy), Double(bounds.height) - original.height)
            selectionRect = Rect2D(x: newX, y: newY, width: original.width, height: original.height)
            needsDisplay = true

        case .resizing(let handle, _, let orig):
            var minX = orig.minX
            var maxX = orig.maxX
            var minY = orig.minY
            var maxY = orig.maxY

            switch handle {
            case .left: minX = pt.x
            case .right: maxX = pt.x
            case .bottom: minY = pt.y
            case .top: maxY = pt.y
            case .topLeft: minX = pt.x; maxY = pt.y
            case .topRight: maxX = pt.x; maxY = pt.y
            case .bottomLeft: minX = pt.x; minY = pt.y
            case .bottomRight: maxX = pt.x; minY = pt.y
            }

            let nx = min(minX, maxX)
            let ny = min(minY, maxY)
            let nw = max(12.0, abs(maxX - minX))
            let nh = max(12.0, abs(maxY - minY))
            selectionRect = Rect2D(x: nx, y: ny, width: nw, height: nh)
            needsDisplay = true

        case .drawingAnnotation(let start, var points):
            if let sel = selectionRect {
                let clamped = Point2D(
                    x: min(max(sel.minX, pt.x), sel.maxX),
                    y: min(max(sel.minY, pt.y), sel.maxY)
                )
                points.append(clamped)
                dragOp = .drawingAnnotation(start: start, points: points)
                updateAnnotationDraft(to: clamped, modifierFlags: event.modifierFlags)
                needsDisplay = true
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let op = dragOp else { return }
        dragOp = nil
        isSpacePanning = false
        lastPanPoint = nil

        switch op {
        case .creating:
            if let rect = selectionRect, rect.width >= 8 && rect.height >= 8 {
                isAdjusting = true
            } else {
                selectionRect = nil
                isAdjusting = false
            }
            layoutToolbar()
            updateCursorForCurrentMouse()
            needsDisplay = true

        case .movingSelection, .resizing:
            layoutToolbar()
            updateCursorForCurrentMouse()
            needsDisplay = true

        case .drawingAnnotation:
            if let item = draftItem {
                document.append(item)
                toolbarModel.canUndo = document.canUndo
                draftItem = nil
            }
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if toolbarModel.activeTool != nil {
            commitActiveTextIfNeeded()
            toolbarModel.activeTool = nil
            layoutToolbar()
            updateCursorForCurrentMouse()
        } else {
            onCancel()
        }
    }

    // MARK: - In-Capture Annotation Drafting

    private func updateAnnotationDraft(to current: Point2D, modifierFlags: NSEvent.ModifierFlags) {
        guard case .drawingAnnotation(let start, let points) = dragOp,
              let tool = toolbarModel.activeTool else { return }
        let style: StrokeColorStyle = .solid(toolbarModel.activeColor)
        let lw = toolbarModel.currentLineWidth
        let shift = modifierFlags.contains(.shift)
        let option = modifierFlags.contains(.option)

        switch tool {
        case .rectangle:
            let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
            draftItem = AnnotationItem(geometry: .rectangle(rect: rect, filled: option), style: style, lineWidth: lw)
        case .circle:
            let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
            draftItem = AnnotationItem(geometry: .circle(rect: rect, filled: option), style: style, lineWidth: lw)
        case .line:
            let end = shift ? GeometryEngine.snapLine(from: start, to: current) : current
            draftItem = AnnotationItem(geometry: .line(start: start, end: end), style: style, lineWidth: lw)
        case .arrow:
            let end = shift ? GeometryEngine.snapLine(from: start, to: current) : current
            draftItem = AnnotationItem(geometry: .arrow(start: start, end: end), style: style, lineWidth: lw)
        case .freehand:
            if shift {
                let end = GeometryEngine.snapLine(from: start, to: current)
                draftItem = AnnotationItem(geometry: .line(start: start, end: end), style: style, lineWidth: lw)
            } else {
                draftItem = AnnotationItem(geometry: .freehand(points), style: style, lineWidth: lw)
            }
        case .mosaic:
            let pixelSize = toolbarModel.currentMosaicPixelSize
            ensurePixelatedCache(pixelSize: pixelSize)
            if toolbarModel.mosaicMode == .block || option {
                let rect = Rect2D(from: start, to: current)
                draftItem = AnnotationItem(geometry: .mosaicRect(rect: rect, pixelSize: pixelSize), style: style, lineWidth: lw)
            } else {
                draftItem = AnnotationItem(
                    geometry: .mosaicStroke(points: points, pixelSize: pixelSize),
                    style: style,
                    lineWidth: toolbarModel.currentMosaicBrushWidth
                )
            }
        case .text:
            break
        }
    }

    // MARK: - Inline Text Input Inside Region Capture

    private func openInlineText(at point: Point2D) {
        commitActiveTextIfNeeded()
        let fontSize = toolbarModel.currentFontSize
        let style: StrokeColorStyle = .solid(toolbarModel.activeColor)
        activeTextOrigin = point
        activeTextFontSize = fontSize
        activeTextStyle = style

        let cgFontSize = CGFloat(fontSize)
        let padX: CGFloat = 10
        let padY: CGFloat = 6
        let font = NSFont.systemFont(ofSize: cgFontSize, weight: .semibold)
        let size = computeRegionTextSize(for: "", font: font, padX: padX, padY: padY)
        let firstLineTopY = CGFloat(point.y) + cgFontSize * 1.13 + padY
        let clampedTopY = min(bounds.height - 8, max(size.height + 8, firstLineTopY))
        let rect = NSRect(
            x: min(max(8, CGFloat(point.x) - padX), bounds.width - size.width - 8),
            y: max(8, clampedTopY - size.height),
            width: size.width,
            height: size.height
        )

        let container = NSView(frame: rect)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.78).cgColor
        container.layer?.cornerRadius = 8
        container.layer?.borderWidth = 1.0
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.32).cgColor

        let field = NSTextField(frame: NSRect(x: padX, y: padY - 1, width: size.width - padX * 2, height: size.height - padY * 2 + 2))
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = false
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.font = font
        field.textColor = NSColor(cgColor: style.primaryColor.cgColor) ?? .white
        field.placeholderAttributedString = NSAttributedString(
            string: L10n.string("text_input.placeholder"),
            attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.45)]
        )
        field.delegate = self
        field.autoresizingMask = [.width, .height]
        container.addSubview(field)
        addSubview(container)

        activeTextContainer = container
        activeTextField = field
        window?.makeFirstResponder(field)
    }

    private func computeRegionTextSize(for text: String, font: NSFont, padX: CGFloat, padY: CGFloat) -> NSSize {
        let lines = text.isEmpty ? [L10n.string("text_input.placeholder")] : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var maxLineW: CGFloat = 0
        for line in lines {
            let sample = line.isEmpty ? " " : line
            maxLineW = max(maxLineW, (sample as NSString).size(withAttributes: [.font: font]).width)
        }
        let maxW = max(200, bounds.width - 24)
        let w = min(maxW, max(180, ceil(maxLineW) + padX * 2 + 28))
        let lineH = ceil(font.pointSize * 1.30)
        let h = min(max(60, bounds.height - 24), CGFloat(max(1, lines.count)) * lineH + ceil(font.pointSize * 0.12) + padY * 2)
        return NSSize(width: w, height: h)
    }

    private func resizeRegionTextContainerToFit() {
        guard let field = activeTextField, let container = activeTextContainer else { return }
        let font = field.font ?? NSFont.systemFont(ofSize: CGFloat(activeTextFontSize), weight: .semibold)
        let text = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        let newSize = computeRegionTextSize(for: text, font: font, padX: 10, padY: 6)
        var frame = container.frame
        if abs(frame.width - newSize.width) > 2 || abs(frame.height - newSize.height) > 2 {
            let topEdge = frame.maxY
            frame.size = newSize
            frame.origin.y = max(8, topEdge - newSize.height)
            if frame.maxX > bounds.width - 8 {
                frame.origin.x = max(8, bounds.width - 8 - newSize.width)
            }
            container.frame = frame
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        resizeRegionTextContainerToFit()
    }

    func commitActiveTextIfNeeded() {
        guard let field = activeTextField, let origin = activeTextOrigin else { return }
        let rawText = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        activeTextContainer?.removeFromSuperview()
        activeTextContainer = nil
        activeTextField = nil
        activeTextOrigin = nil

        guard !trimmed.isEmpty else { return }
        let item = AnnotationItem(
            geometry: .text(origin: origin, content: trimmed, fontSize: activeTextFontSize),
            style: activeTextStyle,
            lineWidth: toolbarModel.currentLineWidth
        )
        document.append(item)
        toolbarModel.canUndo = document.canUndo
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
                resizeRegionTextContainerToFit()
                return true
            }
            commitActiveTextIfNeeded()
            window?.makeFirstResponder(self)
            return true
        }
        if commandSelector == #selector(NSResponder.insertLineBreak(_:)) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            resizeRegionTextContainerToFit()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitActiveTextIfNeeded()
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    // MARK: - Keyboard Handling

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if key == "z" {
                undoRegionAnnotation()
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
            onCancel()
            return
        case 36, 76: // Return / Enter -> Confirm & Copy to clipboard
            if isAdjusting {
                triggerAction(.copy)
                return
            }
        case 49: // Space: pan while creating
            isSpacePanning = true
            lastPanPoint = nil
            return
        case 123, 124, 125, 126: // Arrow keys nudge selection rect
            if isAdjusting, let sel = selectionRect {
                let step: Double = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
                var nx = sel.x
                var ny = sel.y
                switch event.keyCode {
                case 123: nx = max(0, sel.x - step)
                case 124: nx = min(Double(bounds.width) - sel.width, sel.x + step)
                case 125: ny = max(0, sel.y - step)
                case 126: ny = min(Double(bounds.height) - sel.height, sel.y + step)
                default: break
                }
                selectionRect = Rect2D(x: nx, y: ny, width: sel.width, height: sel.height)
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
            isSpacePanning = false
            lastPanPoint = nil
        } else {
            super.keyUp(with: event)
        }
    }
}
