import AppKit
import ScreenMarkCore
import SwiftUI

@MainActor
public final class HoverTooltipState: ObservableObject {
    @Published public var visibleTooltip: String?
    @Published public var activeHoverID: String?
    private var hoverTask: Task<Void, Never>?
    private let delaySeconds: Double

    public init(delaySeconds: Double = 2.0) {
        self.delaySeconds = delaySeconds
    }

    public func beginHover(id: String, text: String) {
        activeHoverID = id
        hoverTask?.cancel()
        hoverTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(self.delaySeconds))
            guard !Task.isCancelled, self.activeHoverID == id else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                self.visibleTooltip = text
            }
        }
    }

    public func endHover(id: String) {
        guard activeHoverID == id else { return }
        activeHoverID = nil
        hoverTask?.cancel()
        hoverTask = nil
        withAnimation(.easeIn(duration: 0.12)) {
            visibleTooltip = nil
        }
    }

    public func dismissImmediately() {
        activeHoverID = nil
        hoverTask?.cancel()
        hoverTask = nil
        visibleTooltip = nil
    }
}

@MainActor
public final class FloatingToolbarPanel: NSPanel {
    public var hasUserPositioned = false
    private let hostingView: NSHostingView<FloatingToolbarView>
    public let tooltipState = HoverTooltipState(delaySeconds: 2.0)
    private nonisolated(unsafe) var screenParametersObserver: NSObjectProtocol?

    public init(controller: AppController) {
        let rootView = FloatingToolbarView(controller: controller, tooltipState: tooltipState)
        let hosting = NSHostingView(rootView: rootView)
        hosting.autoresizingMask = [.width, .height]
        self.hostingView = hosting

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 104),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = OverlayWindowLevel.floatingToolbar.windowLevel
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        // Disable window-background drag globally so it NEVER steals clicks from toolbar icons;
        // dragging is handled explicitly by the left drag handle.
        self.isMovableByWindowBackground = false
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false

        hosting.frame = self.contentRect(forFrameRect: self.frame)
        self.contentView = hosting
        hosting.layoutSubtreeIfNeeded()

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.clampFrameToVisibleScreens()
            }
        }
    }

    deinit {
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func clampFrameToVisibleScreens(preferredScreen: NSScreen? = nil) {
        var visibleFrames = NSScreen.screens.map { Rect2D($0.visibleFrame) }
        if visibleFrames.isEmpty, let fallback = preferredScreen ?? NSScreen.main {
            visibleFrames = [Rect2D(fallback.visibleFrame)]
        }
        guard !visibleFrames.isEmpty else { return }

        let currentRect = Rect2D(frame)
        let clamped = GeometryEngine.clampRect(currentRect, intoVisibleFrames: visibleFrames, margin: 8.0)
        if abs(clamped.x - currentRect.x) > 0.5 || abs(clamped.y - currentRect.y) > 0.5 {
            setFrame(clamped.cgRect, display: true)
        }
    }

    public func setVisible(_ visible: Bool, on screen: NSScreen?) {
        if visible {
            hostingView.layoutSubtreeIfNeeded()
            let fit = hostingView.fittingSize
            let targetWidth = max(1020, ceil(fit.width) + 24)
            let targetHeight: CGFloat = 104
            if !hasUserPositioned, let screen = screen ?? NSScreen.main {
                let x = screen.visibleFrame.midX - targetWidth / 2.0
                let y = screen.visibleFrame.maxY - targetHeight - 10.0
                setFrame(NSRect(x: x, y: y, width: targetWidth, height: targetHeight), display: true)
            } else if abs(frame.width - targetWidth) > 2 {
                let newX = frame.midX - targetWidth / 2.0
                setFrame(NSRect(x: newX, y: frame.origin.y, width: targetWidth, height: targetHeight), display: true)
            }
            clampFrameToVisibleScreens(preferredScreen: screen)
            hostingView.frame = NSRect(origin: .zero, size: frame.size)
            hostingView.layoutSubtreeIfNeeded()
            if !isVisible {
                orderFrontRegardless()
            }
        } else if isVisible {
            tooltipState.dismissImmediately()
            orderOut(nil)
        }
    }
}

struct FloatingToolbarView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var tooltipState: HoverTooltipState

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                // Dedicated window drag handle
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tooltipState.activeHoverID == "drag-handle" ? Color.white.opacity(0.14) : Color.clear)
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 24, height: 28)
                .overlay(
                    DragHandleTrackingRepresentable(
                        id: "drag-handle",
                        tooltip: L10n.string("toolbar.drag_handle_tooltip"),
                        tooltipState: tooltipState
                    )
                )

                // Drawing & selection tools (left)
                HStack(spacing: 3) {
                    ForEach(DrawingTool.allCases) { tool in
                        ToolIconButton(
                            hoverID: "tool-\(tool.rawValue)",
                            systemName: tool.sfSymbolName,
                            helpText: L10n.format("toolbar.tool_tooltip", tool.displayName, tool.shortcutHint),
                            isSelected: controller.state.activeTool == tool,
                            tooltipState: tooltipState
                        ) {
                            controller.selectTool(tool)
                        }
                    }
                }

                Divider().frame(height: 22)

                // 5 Favorite colors + Random Gradient
                HStack(spacing: 4) {
                    ForEach(Array(controller.settings.favoriteColors.enumerated()), id: \.offset) { idx, rgba in
                        let selected = !controller.settings.useRandomGradient && controller.settings.selectedColorIndex == idx
                        ToolbarColorSwatchButton(
                            hoverID: "color-\(idx)",
                            tooltip: L10n.format("toolbar.favorite_color_tooltip", idx + 1, idx + 1),
                            isSelected: selected,
                            tooltipState: tooltipState,
                            action: { controller.selectFavoriteColor(index: idx) }
                        ) {
                            Circle()
                                .fill(rgba.swiftUIColor)
                                .frame(width: 17, height: 17)
                                .overlay(
                                    Circle()
                                        .strokeBorder(selected ? Color.white : Color.black.opacity(0.25), lineWidth: selected ? 2.5 : 1)
                                )
                                .shadow(color: selected ? rgba.swiftUIColor.opacity(0.7) : .clear, radius: 3)
                        }
                    }

                    ToolbarColorSwatchButton(
                        hoverID: "color-gradient",
                        tooltip: L10n.string("toolbar.random_gradient_tooltip"),
                        isSelected: controller.settings.useRandomGradient,
                        tooltipState: tooltipState,
                        action: { controller.toggleRandomGradient() }
                    ) {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [.pink, .orange, .yellow, .cyan, .purple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 18, height: 18)
                            .overlay(
                                Circle()
                                    .strokeBorder(controller.settings.useRandomGradient ? Color.white : Color.clear, lineWidth: 2.5)
                            )
                    }
                }

                Divider().frame(height: 22)

                // Stroke width, highlighter width & linked text size compact adjuster
                let isTextMode = controller.state.activeTool == .text
                let isHighlighterMode = controller.state.activeTool == .highlighter
                let displayedSize: Int = isTextMode
                    ? Int(controller.settings.textFontSize)
                    : (isHighlighterMode ? Int(controller.settings.highlighterWidth) : Int(controller.settings.strokeWidth))
                let minusHelp: String = isTextMode
                    ? L10n.string("toolbar.size_minus.text")
                    : (isHighlighterMode ? L10n.string("toolbar.size_minus.highlighter") : L10n.string("toolbar.size_minus.stroke"))
                let plusHelp: String = isTextMode
                    ? L10n.string("toolbar.size_plus.text")
                    : (isHighlighterMode ? L10n.string("toolbar.size_plus.highlighter") : L10n.string("toolbar.size_plus.stroke"))
                let valueTooltip: String = isTextMode
                    ? L10n.format("toolbar.size_value.text", Int(controller.settings.textFontSize))
                    : (isHighlighterMode
                        ? L10n.format("toolbar.size_value.highlighter", Int(controller.settings.highlighterWidth), Int(controller.settings.strokeWidth))
                        : L10n.format("toolbar.size_value.stroke", Int(controller.settings.strokeWidth), Int(controller.settings.highlighterWidth), Int(controller.settings.textFontSize)))
                HStack(spacing: 2) {
                    ToolIconButton(
                        hoverID: "stroke-minus",
                        systemName: "minus",
                        helpText: minusHelp,
                        isSelected: false,
                        tooltipState: tooltipState
                    ) {
                        controller.adjustStrokeWidth(delta: -1)
                    }
                    ZStack {
                        Text("\(displayedSize)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                    .frame(width: 24, height: 28)
                    .overlay(
                        ToolbarInteractiveOverlay(
                            id: "stroke-value",
                            tooltip: valueTooltip,
                            disabled: true,
                            tooltipState: tooltipState,
                            onPressChanged: { _ in },
                            onClick: {}
                        )
                    )
                    ToolIconButton(
                        hoverID: "stroke-plus",
                        systemName: "plus",
                        helpText: plusHelp,
                        isSelected: false,
                        tooltipState: tooltipState
                    ) {
                        controller.adjustStrokeWidth(delta: 1)
                    }
                }

                Divider().frame(height: 22)

                // Mode toggles (right-center)
                ToolIconButton(
                    hoverID: "mode-autoerase",
                    systemName: "timer",
                    helpText: L10n.string("toolbar.auto_erase_tooltip"),
                    isSelected: controller.settings.autoEraseEnabled,
                    tooltipState: tooltipState
                ) {
                    controller.toggleAutoErase()
                }

                ToolIconButton(
                    hoverID: "mode-passthrough",
                    systemName: "cursorarrow.click.2",
                    helpText: L10n.string("toolbar.pass_through_tooltip"),
                    isSelected: controller.state.effectivePassThrough,
                    tooltipState: tooltipState
                ) {
                    controller.toggleInteractivePassThrough()
                }

                ToolIconButton(
                    hoverID: "mode-whiteboard",
                    systemName: "rectangle.on.rectangle.angled",
                    helpText: L10n.string("toolbar.whiteboard_tooltip"),
                    isSelected: controller.state.isWhiteboardActive,
                    tooltipState: tooltipState
                ) {
                    controller.toggleWhiteboard()
                }

                if controller.state.isWhiteboardActive {
                    let page = controller.state.whiteboardPages.currentIndex + 1
                    let total = controller.state.whiteboardPages.pageCount
                    Text(L10n.format("toolbar.whiteboard_page", page, total))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 6)
                    ToolIconButton(
                        hoverID: "wb-prev",
                        systemName: "chevron.left",
                        helpText: "Previous page",
                        isSelected: false,
                        tooltipState: tooltipState
                    ) { controller.whiteboardPreviousPage() }
                    ToolIconButton(
                        hoverID: "wb-next",
                        systemName: "chevron.right",
                        helpText: "Next page",
                        isSelected: false,
                        tooltipState: tooltipState
                    ) { controller.whiteboardNextPage() }
                }

                Divider().frame(height: 22)

                // Right-side actions: Undo, Redo, Clear, Full Screenshot, Region Screenshot, Cheatsheet, Settings, Close
                ToolIconButton(
                    hoverID: "act-undo",
                    systemName: "arrow.uturn.backward",
                    helpText: controller.state.activeDocument.canUndo ? L10n.string("toolbar.undo_tooltip") : L10n.string("toolbar.undo_disabled_tooltip"),
                    isSelected: false,
                    disabled: !controller.state.activeDocument.canUndo,
                    tooltipState: tooltipState
                ) {
                    controller.undoAnnotation()
                }

                ToolIconButton(
                    hoverID: "act-redo",
                    systemName: "arrow.uturn.forward",
                    helpText: controller.state.activeDocument.canRedo ? L10n.string("toolbar.redo_tooltip") : L10n.string("toolbar.redo_disabled_tooltip"),
                    isSelected: false,
                    disabled: !controller.state.activeDocument.canRedo,
                    tooltipState: tooltipState
                ) {
                    controller.redoAnnotation()
                }

                ToolIconButton(
                    hoverID: "act-clear",
                    systemName: "trash",
                    helpText: L10n.string("toolbar.clear_tooltip"),
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.clearAnnotations()
                }

                ToolIconButton(
                    hoverID: "act-shot-full",
                    systemName: "camera",
                    helpText: L10n.format("toolbar.capture_full_tooltip", controller.settings.shortcut(for: .captureFullScreen).displayString),
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.captureFullScreenToClipboard()
                }

                ToolIconButton(
                    hoverID: "act-shot-region",
                    systemName: "crop",
                    helpText: L10n.format("toolbar.capture_region_tooltip", controller.settings.shortcut(for: .captureRegion).displayString),
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.beginRegionScreenshotToClipboard()
                }

                ToolIconButton(
                    hoverID: "act-cheatsheet",
                    systemName: "questionmark.circle",
                    helpText: L10n.string("toolbar.cheatsheet_tooltip"),
                    isSelected: controller.state.isShortcutsCheatsheetVisible,
                    tooltipState: tooltipState
                ) {
                    controller.toggleShortcutsCheatsheet()
                }

                ToolIconButton(
                    hoverID: "act-settings",
                    systemName: "gearshape",
                    helpText: L10n.string("toolbar.settings_tooltip"),
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.openPreferences()
                }

                ToolIconButton(
                    hoverID: "act-exit",
                    systemName: "xmark.circle.fill",
                    helpText: L10n.string("toolbar.exit_tooltip"),
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.exitAnnotationMode()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
            .fixedSize()

            // Status banner or 2-second delayed hover tooltip pill
            if let message = controller.statusBannerMessage {
                Text(message)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
            } else if let tip = tooltipState.visibleTooltip {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .systemCyan))
                    Text(tip)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color(white: 0.08, opacity: 0.92), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(nsColor: .systemCyan).opacity(0.50), lineWidth: 0.9))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                Color.clear.frame(height: 24)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Full-bounds AppKit-backed icon button: every pixel inside the 28×28 rounded highlight box
/// reliably receives clicks and 2-second hover tooltips on BOTH left and right sides of the toolbar.
private struct ToolIconButton: View {
    let hoverID: String
    let systemName: String
    let helpText: String
    let isSelected: Bool
    var disabled: Bool = false
    @ObservedObject var tooltipState: HoverTooltipState
    let action: () -> Void

    @State private var isPressed = false

    private var isHovered: Bool {
        tooltipState.activeHoverID == hoverID
    }

    var body: some View {
        let highlighted = isSelected || (!disabled && isPressed)
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    highlighted
                        ? Color.accentColor
                        : (isHovered ? Color.white.opacity(0.18) : Color.clear)
                )
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(
                    highlighted
                        ? Color.white
                        : (disabled ? Color.secondary.opacity(0.45) : Color.primary)
                )
        }
        .frame(width: 28, height: 28)
        .overlay(
            ToolbarInteractiveOverlay(
                id: hoverID,
                tooltip: helpText,
                disabled: disabled,
                tooltipState: tooltipState,
                onPressChanged: { pressed in isPressed = pressed },
                onClick: action
            )
        )
    }
}

private struct ToolbarColorSwatchButton<Content: View>: View {
    let hoverID: String
    let tooltip: String
    let isSelected: Bool
    @ObservedObject var tooltipState: HoverTooltipState
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var isPressed = false

    private var isHovered: Bool {
        tooltipState.activeHoverID == hoverID
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHovered || isPressed ? Color.white.opacity(0.15) : Color.clear)
            content()
                .scaleEffect(isPressed ? 0.92 : 1.0)
        }
        .frame(width: 24, height: 28)
        .overlay(
            ToolbarInteractiveOverlay(
                id: hoverID,
                tooltip: tooltip,
                disabled: false,
                tooltipState: tooltipState,
                onPressChanged: { pressed in isPressed = pressed },
                onClick: action
            )
        )
    }
}

/// Native AppKit NSView overlay covering 100% of the button box:
/// - `mouseDownCanMoveWindow = false` prevents window-drag hijacking
/// - `.activeAlways` NSTrackingArea guarantees 2-second hover tooltips even when inactive
/// - Direct `mouseDown`/`mouseUp` handles clicks anywhere inside the box, left or right
private struct ToolbarInteractiveOverlay: NSViewRepresentable {
    let id: String
    let tooltip: String
    let disabled: Bool
    let tooltipState: HoverTooltipState
    let onPressChanged: (Bool) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> InteractiveCellNSView {
        let view = InteractiveCellNSView()
        view.configure(
            id: id,
            tooltip: tooltip,
            disabled: disabled,
            tooltipState: tooltipState,
            onPressChanged: onPressChanged,
            onClick: onClick
        )
        return view
    }

    func updateNSView(_ nsView: InteractiveCellNSView, context: Context) {
        nsView.configure(
            id: id,
            tooltip: tooltip,
            disabled: disabled,
            tooltipState: tooltipState,
            onPressChanged: onPressChanged,
            onClick: onClick
        )
    }

    final class InteractiveCellNSView: NSView {
        private var trackingArea: NSTrackingArea?
        private var hoverID: String = ""
        private var tooltipText: String = ""
        private var isDisabled: Bool = false
        private weak var tooltipState: HoverTooltipState?
        private var onPressChanged: ((Bool) -> Void)?
        private var onClick: (() -> Void)?
        private var isTrackingPress = false

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        func configure(
            id: String,
            tooltip: String,
            disabled: Bool,
            tooltipState: HoverTooltipState,
            onPressChanged: @escaping (Bool) -> Void,
            onClick: @escaping () -> Void
        ) {
            self.hoverID = id
            self.tooltipText = tooltip
            self.isDisabled = disabled
            self.tooltipState = tooltipState
            self.onPressChanged = onPressChanged
            self.onClick = onClick
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            let id = hoverID
            let text = tooltipText
            let state = tooltipState
            Task { @MainActor in
                state?.beginHover(id: id, text: text)
            }
        }

        override func mouseExited(with event: NSEvent) {
            let id = hoverID
            let state = tooltipState
            if isTrackingPress {
                isTrackingPress = false
                onPressChanged?(false)
            }
            Task { @MainActor in
                state?.endHover(id: id)
            }
        }

        override func mouseDown(with event: NSEvent) {
            guard !isDisabled else { return }
            isTrackingPress = true
            onPressChanged?(true)
            let state = tooltipState
            Task { @MainActor in
                state?.dismissImmediately()
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard isTrackingPress else { return }
            let pt = convert(event.locationInWindow, from: nil)
            onPressChanged?(bounds.contains(pt))
        }

        override func mouseUp(with event: NSEvent) {
            guard isTrackingPress else { return }
            isTrackingPress = false
            onPressChanged?(false)
            let pt = convert(event.locationInWindow, from: nil)
            if bounds.contains(pt) && !isDisabled {
                onClick?()
            }
        }
    }
}

/// Dedicated drag handle view that lets users drag the floating toolbar smoothly by its left grip.
private struct DragHandleTrackingRepresentable: NSViewRepresentable {
    let id: String
    let tooltip: String
    let tooltipState: HoverTooltipState

    func makeNSView(context: Context) -> DragHandleNSView {
        let v = DragHandleNSView()
        v.configure(id: id, tooltip: tooltip, tooltipState: tooltipState)
        return v
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.configure(id: id, tooltip: tooltip, tooltipState: tooltipState)
    }

    final class DragHandleNSView: NSView {
        private var trackingArea: NSTrackingArea?
        private var hoverID: String = ""
        private var tooltipText: String = ""
        private weak var tooltipState: HoverTooltipState?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        func configure(id: String, tooltip: String, tooltipState: HoverTooltipState) {
            self.hoverID = id
            self.tooltipText = tooltip
            self.tooltipState = tooltipState
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            let id = hoverID
            let text = tooltipText
            let state = tooltipState
            NSCursor.openHand.set()
            Task { @MainActor in
                state?.beginHover(id: id, text: text)
            }
        }

        override func mouseExited(with event: NSEvent) {
            let id = hoverID
            let state = tooltipState
            NSCursor.arrow.set()
            Task { @MainActor in
                state?.endHover(id: id)
            }
        }

        override func mouseDown(with event: NSEvent) {
            let state = tooltipState
            Task { @MainActor in
                state?.dismissImmediately()
            }
            if let panel = window as? FloatingToolbarPanel {
                panel.hasUserPositioned = true
            }
            window?.performDrag(with: event)
        }
    }
}

extension RGBAColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    init(nsColor: NSColor) {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.init(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: Double(converted.alphaComponent)
        )
    }
}
