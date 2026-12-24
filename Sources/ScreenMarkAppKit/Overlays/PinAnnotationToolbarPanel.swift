import AppKit
import ScreenMarkCore
import SwiftUI

/// Floating non-activating toolbar anchored below/above a pinned screenshot while
/// the user is re-annotating it in place.
@MainActor
public final class PinAnnotationToolbarPanel: NSPanel {
    private let hostingView: NSHostingView<PinAnnotationToolbarView>
    private var lastPinFrame: NSRect = .zero

    init(
        model: RegionToolbarModel,
        onSelectTool: @escaping (DrawingTool) -> Void,
        onStyleChanged: @escaping (_ updateSize: Bool, _ updateColor: Bool) -> Void,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onDone: @escaping () -> Void
    ) {
        let rootView = PinAnnotationToolbarView(
            model: model,
            onSelectTool: onSelectTool,
            onStyleChanged: onStyleChanged,
            onUndo: onUndo,
            onRedo: onRedo,
            onCancel: onCancel,
            onSave: onSave,
            onDone: onDone
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.autoresizingMask = [.width, .height]
        self.hostingView = hosting

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 84),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = OverlayWindowLevel.pinAnnotationToolbar.windowLevel
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isMovableByWindowBackground = false
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false

        hosting.frame = contentRect(forFrameRect: frame)
        self.contentView = hosting
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func reposition(relativeTo pinFrame: NSRect) {
        lastPinFrame = pinFrame
        hostingView.layoutSubtreeIfNeeded()
        let fit = hostingView.fittingSize
        let size = CGSize(width: max(220, ceil(fit.width)), height: max(40, ceil(fit.height)))
        let visibleFrames = NSScreen.screens.map { Rect2D($0.visibleFrame) }
        let resolved = PinAnnotationToolbarLayout.resolveFrame(
            pinFrame: Rect2D(pinFrame),
            toolbarSize: size,
            visibleFrames: visibleFrames
        )
        setFrame(resolved.cgRect, display: true)
        hostingView.frame = NSRect(origin: .zero, size: resolved.cgRect.size)
    }

    public func relayout() {
        guard lastPinFrame.width > 0 && lastPinFrame.height > 0 else { return }
        reposition(relativeTo: lastPinFrame)
    }
}

private struct PinAnnotationToolbarView: View {
    @ObservedObject var model: RegionToolbarModel
    let onSelectTool: (DrawingTool) -> Void
    let onStyleChanged: (_ updateSize: Bool, _ updateColor: Bool) -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onCancel: () -> Void
    let onSave: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            HStack(spacing: 3) {
                ForEach(RegionToolbarModel.regionTools) { tool in
                    PinBarIconButton(
                        systemName: tool.sfSymbolName,
                        helpText: L10n.format("toolbar.tool_tooltip", tool.displayName, tool.shortcutHint),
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

                PinBarIconButton(
                    systemName: "arrow.uturn.backward",
                    helpText: L10n.string("region.bar.undo"),
                    isSelected: false,
                    disabled: !model.canUndo,
                    tint: .white
                ) {
                    onUndo()
                }

                PinBarIconButton(
                    systemName: "arrow.uturn.forward",
                    helpText: L10n.string("toolbar.redo_tooltip"),
                    isSelected: false,
                    disabled: !model.canRedo,
                    tint: .white
                ) {
                    onRedo()
                }

                Divider()
                    .frame(height: 18)
                    .overlay(Color.white.opacity(0.22))
                    .padding(.horizontal, 2)

                PinBarIconButton(
                    systemName: "xmark",
                    helpText: L10n.string("pin.bar.cancel"),
                    isSelected: false,
                    tint: Color.white.opacity(0.88)
                ) {
                    onCancel()
                }

                PinBarIconButton(
                    systemName: "arrow.down.to.line",
                    helpText: L10n.string("pin.bar.save"),
                    isSelected: false,
                    tint: .white
                ) {
                    onSave()
                }

                PinBarIconButton(
                    systemName: "checkmark",
                    helpText: L10n.string("pin.bar.done"),
                    isSelected: false,
                    tint: Color(hex: 0x4CD964)
                ) {
                    onDone()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(white: 0.12, opacity: 0.92), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.9)
            )
            .shadow(color: .black.opacity(0.38), radius: 12, y: 4)

            if let tool = model.activeTool, tool != .eraser {
                HStack(spacing: 8) {
                    if tool == .mosaic {
                        HStack(spacing: 4) {
                            subPill(L10n.string("region.mosaic.brush"), active: model.mosaicMode == .brush) {
                                model.mosaicMode = .brush
                                onStyleChanged(false, false)
                            }
                            subPill(L10n.string("region.mosaic.block"), active: model.mosaicMode == .block) {
                                model.mosaicMode = .block
                                onStyleChanged(false, false)
                            }
                        }
                        Divider().frame(height: 14).overlay(Color.white.opacity(0.2))
                        HStack(spacing: 4) {
                            Text(L10n.string("region.mosaic.grain"))
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.75))
                            subPill(L10n.string("region.mosaic.fine"), active: model.mosaicPixelTier == 0) {
                                model.mosaicPixelTier = 0
                                onStyleChanged(true, false)
                            }
                            subPill(L10n.string("region.mosaic.medium"), active: model.mosaicPixelTier == 1) {
                                model.mosaicPixelTier = 1
                                onStyleChanged(true, false)
                            }
                            subPill(L10n.string("region.mosaic.coarse"), active: model.mosaicPixelTier == 2) {
                                model.mosaicPixelTier = 2
                                onStyleChanged(true, false)
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            ForEach(0..<3, id: \.self) { tier in
                                let dotSize: CGFloat = tier == 0 ? 5.5 : (tier == 1 ? 8.5 : 11.5)
                                Button {
                                    model.strokeSizeTier = tier
                                    onStyleChanged(true, false)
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
                                let selected = !model.useRandomGradient && model.selectedColorIndex == idx
                                Button {
                                    model.useRandomGradient = false
                                    model.selectedColorIndex = idx
                                    onStyleChanged(false, true)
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

                            Button {
                                model.useRandomGradient.toggle()
                                onStyleChanged(false, true)
                            } label: {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [.pink, .orange, .yellow, .cyan, .purple],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 15, height: 15)
                                    .overlay(
                                        Circle().strokeBorder(model.useRandomGradient ? Color.white : Color.white.opacity(0.25), lineWidth: model.useRandomGradient ? 2.2 : 0.8)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(L10n.string("toolbar.random_gradient_tooltip"))
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(white: 0.12, opacity: 0.92), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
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

private struct PinBarIconButton: View {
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
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(disabled ? Color.white.opacity(0.30) : tint)
                .frame(width: 26, height: 26)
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
