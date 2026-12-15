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
    private var hasUserPositioned = false
    private let hostingView: NSHostingView<FloatingToolbarView>
    public let tooltipState = HoverTooltipState(delaySeconds: 2.0)

    public init(controller: AppController) {
        let rootView = FloatingToolbarView(controller: controller, tooltipState: tooltipState)
        let hosting = NSHostingView(rootView: rootView)
        self.hostingView = hosting

        let initialSize = hosting.fittingSize
        let width = max(920, initialSize.width + 8)
        let height = max(98, initialSize.height + 28)

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isMovableByWindowBackground = true
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false

        hosting.frame = self.contentRect(forFrameRect: self.frame)
        self.contentView = hosting
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public override func mouseDragged(with event: NSEvent) {
        hasUserPositioned = true
        tooltipState.dismissImmediately()
        super.mouseDragged(with: event)
    }

    public func setVisible(_ visible: Bool, on screen: NSScreen?) {
        if visible {
            let fit = hostingView.fittingSize
            let targetWidth = max(920, ceil(fit.width) + 12)
            let targetHeight: CGFloat = 98
            if !hasUserPositioned, let screen = screen ?? NSScreen.main {
                let x = screen.visibleFrame.midX - targetWidth / 2.0
                let y = screen.visibleFrame.maxY - targetHeight - 10.0
                setFrame(NSRect(x: x, y: y, width: targetWidth, height: targetHeight), display: true)
            } else if abs(frame.width - targetWidth) > 2 {
                let newX = frame.midX - targetWidth / 2.0
                setFrame(NSRect(x: newX, y: frame.origin.y, width: targetWidth, height: targetHeight), display: true)
            }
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
            HStack(spacing: 6) {
                // Drag handle
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 26)
                    .padding(.leading, 2)
                    .background(
                        ActiveHoverTracker(
                            id: "drag-handle",
                            tooltip: "按住拖拽可自由移动工具条位置",
                            tooltipState: tooltipState
                        )
                    )

                // Drawing tools
                HStack(spacing: 3) {
                    ForEach(DrawingTool.allCases) { tool in
                        ToolIconButton(
                            hoverID: "tool-\(tool.rawValue)",
                            systemName: tool.sfSymbolName,
                            helpText: "\(tool.displayName)（\(tool.shortcutHint)）",
                            isSelected: controller.state.activeTool == tool,
                            tooltipState: tooltipState
                        ) {
                            controller.selectTool(tool)
                        }
                    }
                }

                Divider().frame(height: 22)

                // 5 Favorite colors + Random Gradient
                HStack(spacing: 5) {
                    ForEach(Array(controller.settings.favoriteColors.enumerated()), id: \.offset) { idx, rgba in
                        let selected = !controller.settings.useRandomGradient && controller.settings.selectedColorIndex == idx
                        Button {
                            tooltipState.dismissImmediately()
                            controller.selectFavoriteColor(index: idx)
                        } label: {
                            Circle()
                                .fill(rgba.swiftUIColor)
                                .frame(width: 17, height: 17)
                                .overlay(
                                    Circle()
                                        .strokeBorder(selected ? Color.white : Color.black.opacity(0.25), lineWidth: selected ? 2.5 : 1)
                                )
                                .shadow(color: selected ? rgba.swiftUIColor.opacity(0.7) : .clear, radius: 3)
                                .frame(width: 22, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(
                            ActiveHoverTracker(
                                id: "color-\(idx)",
                                tooltip: "常用色 \(idx + 1)（按键 \(idx + 1)）",
                                tooltipState: tooltipState
                            )
                        )
                    }

                    Button {
                        tooltipState.dismissImmediately()
                        controller.toggleRandomGradient()
                    } label: {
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
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(
                        ActiveHoverTracker(
                            id: "color-gradient",
                            tooltip: "随机渐变色模式（按键 6）",
                            tooltipState: tooltipState
                        )
                    )
                }

                Divider().frame(height: 22)

                // Stroke width compact adjuster
                HStack(spacing: 2) {
                    ToolIconButton(
                        hoverID: "stroke-minus",
                        systemName: "minus",
                        helpText: "减小线条粗细（[）",
                        isSelected: false,
                        tooltipState: tooltipState
                    ) {
                        controller.adjustStrokeWidth(delta: -1)
                    }
                    Text("\(Int(controller.settings.strokeWidth))")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .frame(width: 20, height: 26)
                        .background(
                            ActiveHoverTracker(
                                id: "stroke-value",
                                tooltip: "当前画笔粗细：\(Int(controller.settings.strokeWidth)) pt（按键 [ / ] 调整）",
                                tooltipState: tooltipState
                            )
                        )
                    ToolIconButton(
                        hoverID: "stroke-plus",
                        systemName: "plus",
                        helpText: "增大线条粗细（]）",
                        isSelected: false,
                        tooltipState: tooltipState
                    ) {
                        controller.adjustStrokeWidth(delta: 1)
                    }
                }

                Divider().frame(height: 22)

                // Mode toggles
                ToolIconButton(
                    hoverID: "mode-autoerase",
                    systemName: "timer",
                    helpText: "自动擦除：绘制后自动淡出（按住 Control 临时反转）",
                    isSelected: controller.settings.autoEraseEnabled,
                    tooltipState: tooltipState
                ) {
                    controller.toggleAutoErase()
                }

                ToolIconButton(
                    hoverID: "mode-passthrough",
                    systemName: "cursorarrow.click.2",
                    helpText: "交互穿透模式：保留标注并直接点击底层应用（按住 Fn）",
                    isSelected: controller.state.effectivePassThrough,
                    tooltipState: tooltipState
                ) {
                    controller.toggleInteractivePassThrough()
                }

                ToolIconButton(
                    hoverID: "mode-whiteboard",
                    systemName: "rectangle.on.rectangle.angled",
                    helpText: "切换白板画布（W）",
                    isSelected: controller.state.isWhiteboardActive,
                    tooltipState: tooltipState
                ) {
                    controller.toggleWhiteboard()
                }

                Divider().frame(height: 22)

                // Actions: Undo, Redo, Clear, Full Screenshot, Region Screenshot, Cheatsheet, Settings, Close
                ToolIconButton(
                    hoverID: "act-undo",
                    systemName: "arrow.uturn.backward",
                    helpText: "撤销上一步操作（⌘Z）",
                    isSelected: false,
                    disabled: !controller.state.activeDocument.canUndo,
                    tooltipState: tooltipState
                ) {
                    controller.undoAnnotation()
                }

                ToolIconButton(
                    hoverID: "act-redo",
                    systemName: "arrow.uturn.forward",
                    helpText: "重做（⌘⇧Z）",
                    isSelected: false,
                    disabled: !controller.state.activeDocument.canRedo,
                    tooltipState: tooltipState
                ) {
                    controller.redoAnnotation()
                }

                ToolIconButton(
                    hoverID: "act-clear",
                    systemName: "trash",
                    helpText: "清空全部标注（⌫）",
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.clearAnnotations()
                }

                ToolIconButton(
                    hoverID: "act-shot-full",
                    systemName: "camera",
                    helpText: "全屏截图并复制到剪贴板（画屏按 S / 全局 \(controller.settings.shortcut(for: .captureFullScreen).displayString)）",
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.captureFullScreenToClipboard()
                }

                ToolIconButton(
                    hoverID: "act-shot-region",
                    systemName: "crop",
                    helpText: "框选区域截图并复制到剪贴板（画屏按 X / 全局 \(controller.settings.shortcut(for: .captureRegion).displayString)）",
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.beginRegionScreenshotToClipboard()
                }

                ToolIconButton(
                    hoverID: "act-cheatsheet",
                    systemName: "questionmark.circle",
                    helpText: "打开快捷键速查表（/）",
                    isSelected: controller.state.isShortcutsCheatsheetVisible,
                    tooltipState: tooltipState
                ) {
                    controller.toggleShortcutsCheatsheet()
                }

                ToolIconButton(
                    hoverID: "act-settings",
                    systemName: "gearshape",
                    helpText: "打开偏好设置（⌘,）",
                    isSelected: false,
                    tooltipState: tooltipState
                ) {
                    controller.openPreferences()
                }

                ToolIconButton(
                    hoverID: "act-exit",
                    systemName: "xmark.circle.fill",
                    helpText: "退出屏幕标注模式（Esc）",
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
                .background(Color(white: 0.08, opacity: 0.90), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(nsColor: .systemCyan).opacity(0.45), lineWidth: 0.9))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                Color.clear.frame(height: 24)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ToolIconButton: View {
    let hoverID: String
    let systemName: String
    let helpText: String
    let isSelected: Bool
    var disabled: Bool = false
    @ObservedObject var tooltipState: HoverTooltipState
    let action: () -> Void

    private var isHovered: Bool {
        tooltipState.activeHoverID == hoverID
    }

    var body: some View {
        Button {
            tooltipState.dismissImmediately()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(isSelected ? Color.white : (disabled ? Color.secondary.opacity(0.45) : Color.primary))
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isSelected
                                ? Color.accentColor
                                : (isHovered ? Color.white.opacity(0.16) : Color.white.opacity(0.001))
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .background(
            ActiveHoverTracker(
                id: hoverID,
                tooltip: helpText,
                tooltipState: tooltipState
            )
        )
    }
}

/// Uses AppKit's `.activeAlways` NSTrackingArea so hover detection works reliably
/// even inside non-activating floating panels and when another application is frontmost.
private struct ActiveHoverTracker: NSViewRepresentable {
    let id: String
    let tooltip: String
    let tooltipState: HoverTooltipState

    func makeNSView(context: Context) -> HoverTrackingNSView {
        let view = HoverTrackingNSView()
        view.configure(id: id, tooltip: tooltip, tooltipState: tooltipState)
        return view
    }

    func updateNSView(_ nsView: HoverTrackingNSView, context: Context) {
        nsView.configure(id: id, tooltip: tooltip, tooltipState: tooltipState)
    }

    final class HoverTrackingNSView: NSView {
        private var trackingArea: NSTrackingArea?
        private var hoverID: String = ""
        private var tooltipText: String = ""
        private weak var tooltipState: HoverTooltipState?

        func configure(id: String, tooltip: String, tooltipState: HoverTooltipState) {
            self.hoverID = id
            self.tooltipText = tooltip
            self.tooltipState = tooltipState
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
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
            Task { @MainActor in
                state?.endHover(id: id)
            }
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
