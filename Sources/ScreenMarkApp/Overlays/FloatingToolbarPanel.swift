import AppKit
import ScreenMarkCore
import SwiftUI

@MainActor
public final class FloatingToolbarPanel: NSPanel {
    private var hasUserPositioned = false
    private let hostingView: NSHostingView<FloatingToolbarView>

    public init(controller: AppController) {
        let rootView = FloatingToolbarView(controller: controller)
        let hosting = NSHostingView(rootView: rootView)
        self.hostingView = hosting

        let initialSize = hosting.fittingSize
        let width = max(900, initialSize.width + 8)
        let height = max(92, initialSize.height + 28)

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
        self.isReleasedWhenClosed = false

        hosting.frame = self.contentRect(forFrameRect: self.frame)
        self.contentView = hosting
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public override func mouseDragged(with event: NSEvent) {
        hasUserPositioned = true
        super.mouseDragged(with: event)
    }

    public func setVisible(_ visible: Bool, on screen: NSScreen?) {
        if visible {
            let fit = hostingView.fittingSize
            let targetWidth = max(900, ceil(fit.width) + 12)
            let targetHeight: CGFloat = 94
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
            orderOut(nil)
        }
    }
}

struct FloatingToolbarView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                // Drag handle
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)

                // Drawing tools
                HStack(spacing: 3) {
                    ForEach(DrawingTool.allCases) { tool in
                        ToolIconButton(
                            systemName: tool.sfSymbolName,
                            helpText: "\(tool.displayName) (\(tool.shortcutHint))",
                            isSelected: controller.state.activeTool == tool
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
                        }
                        .buttonStyle(.plain)
                        .help("常用色 \(idx + 1)（按键 \(idx + 1)）")
                    }

                    Button {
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
                    }
                    .buttonStyle(.plain)
                    .help("随机渐变色模式（按键 6）")
                }

                Divider().frame(height: 22)

                // Stroke width compact adjuster
                HStack(spacing: 2) {
                    ToolIconButton(systemName: "minus", helpText: "减小线条粗细（[）", isSelected: false) {
                        controller.adjustStrokeWidth(delta: -1)
                    }
                    Text("\(Int(controller.settings.strokeWidth))")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .frame(width: 20)
                    ToolIconButton(systemName: "plus", helpText: "增大线条粗细（]）", isSelected: false) {
                        controller.adjustStrokeWidth(delta: 1)
                    }
                }

                Divider().frame(height: 22)

                // Mode toggles
                ToolIconButton(
                    systemName: "timer",
                    helpText: "自动擦除（绘制时按住 Control 可临时反转）",
                    isSelected: controller.settings.autoEraseEnabled
                ) {
                    controller.toggleAutoErase()
                }

                ToolIconButton(
                    systemName: "cursorarrow.click.2",
                    helpText: "交互穿透模式（按住 Fn 临时操作底层应用）",
                    isSelected: controller.state.effectivePassThrough
                ) {
                    controller.toggleInteractivePassThrough()
                }

                ToolIconButton(
                    systemName: "rectangle.on.rectangle.angled",
                    helpText: "切换白板（W）",
                    isSelected: controller.state.isWhiteboardActive
                ) {
                    controller.toggleWhiteboard()
                }

                Divider().frame(height: 22)

                // Actions: Undo, Redo, Clear, Screenshot, Cheatsheet, Settings, Close
                ToolIconButton(
                    systemName: "arrow.uturn.backward",
                    helpText: "撤销（⌘Z）",
                    isSelected: false,
                    disabled: !controller.state.activeDocument.canUndo
                ) {
                    controller.undoAnnotation()
                }

                ToolIconButton(
                    systemName: "arrow.uturn.forward",
                    helpText: "重做（⌘⇧Z）",
                    isSelected: false,
                    disabled: !controller.state.activeDocument.canRedo
                ) {
                    controller.redoAnnotation()
                }

                ToolIconButton(
                    systemName: "trash",
                    helpText: "清空全部标注（⌫）",
                    isSelected: false
                ) {
                    controller.clearAnnotations()
                }

                ToolIconButton(
                    systemName: "camera",
                    helpText: "全屏截图并复制到剪贴板（⌃⇧S）",
                    isSelected: false
                ) {
                    controller.captureFullScreenToClipboard()
                }

                ToolIconButton(
                    systemName: "crop",
                    helpText: "框选区域截图并复制到剪贴板（⌃⇧X）",
                    isSelected: false
                ) {
                    controller.beginRegionScreenshotToClipboard()
                }

                ToolIconButton(
                    systemName: "questionmark.circle",
                    helpText: "快捷键速查（/）",
                    isSelected: controller.state.isShortcutsCheatsheetVisible
                ) {
                    controller.toggleShortcutsCheatsheet()
                }

                ToolIconButton(
                    systemName: "gearshape",
                    helpText: "偏好设置（⌘,）",
                    isSelected: false
                ) {
                    controller.openPreferences()
                }

                ToolIconButton(
                    systemName: "xmark.circle.fill",
                    helpText: "退出屏幕标注（Esc）",
                    isSelected: false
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

            if let message = controller.statusBannerMessage {
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.78), in: Capsule())
            } else {
                Color.clear.frame(height: 22)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ToolIconButton: View {
    let systemName: String
    let helpText: String
    let isSelected: Bool
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26)
                .foregroundStyle(isSelected ? Color.white : (disabled ? Color.secondary.opacity(0.45) : Color.primary))
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(helpText)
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
