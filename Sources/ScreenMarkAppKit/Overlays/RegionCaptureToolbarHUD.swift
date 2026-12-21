import ScreenMarkCore
import SwiftUI

enum MosaicDrawMode: String, CaseIterable {
    case brush
    case block
}

@MainActor
final class RegionToolbarModel: ObservableObject {
    static let regionTools: [DrawingTool] = [
        .select, .rectangle, .circle, .line, .arrow, .freehand, .highlighter,
        .mosaic, .gaussianBlur, .numberedBubble, .text, .eraser
    ]

    @Published var activeTool: DrawingTool? = nil
    @Published var selectedColorIndex: Int
    @Published var useRandomGradient: Bool
    @Published var strokeSizeTier: Int = 1 // 0: thin, 1: medium, 2: thick
    @Published var mosaicMode: MosaicDrawMode = .brush
    @Published var mosaicPixelTier: Int = 1 // 0: 8pt, 1: 12pt, 2: 18pt
    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    @Published var isVisible: Bool = false

    let colors: [RGBAColor]
    private var lastGradient: GradientPalette?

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

    var currentHighlighterWidth: Double {
        switch strokeSizeTier {
        case 0: return 14.0
        case 2: return 32.0
        default: return 22.0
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
        self.useRandomGradient = settings.useRandomGradient
    }

    func nextStrokeStyle() -> StrokeColorStyle {
        if useRandomGradient {
            let palette = GradientPalette.random(excluding: lastGradient)
            lastGradient = palette
            return .gradient(palette)
        }
        return .solid(activeColor)
    }

    func effectiveSettings(basedOn base: AppSettings) -> AppSettings {
        var copy = base
        copy.strokeWidth = currentLineWidth
        copy.highlighterWidth = currentHighlighterWidth
        copy.textFontSize = currentFontSize
        copy.useRandomGradient = useRandomGradient
        copy.selectedColorIndex = selectedColorIndex
        return copy
    }
}

struct RegionCaptureToolbarView: View {
    @ObservedObject var model: RegionToolbarModel
    let onSelectTool: (DrawingTool) -> Void
    let onStyleChanged: (_ updateSize: Bool, _ updateColor: Bool) -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onPin: () -> Void
    let onHang: () -> Void
    let onOCR: () -> Void
    let onCancel: () -> Void
    let onSave: () -> Void
    let onConfirm: () -> Void
    let onRecord: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 3) {
                ForEach(RegionToolbarModel.regionTools) { tool in
                    RegionBarIconButton(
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
                    systemName: "arrow.uturn.forward",
                    helpText: L10n.string("toolbar.redo_tooltip"),
                    isSelected: false,
                    disabled: !model.canRedo,
                    tint: .white
                ) {
                    onRedo()
                }

                RegionBarIconButton(
                    systemName: "pin",
                    helpText: L10n.string("region.bar.pin"),
                    isSelected: false,
                    tint: .white
                ) {
                    onPin()
                }

                RegionBarIconButton(
                    systemName: "hanger",
                    helpText: L10n.string("region.bar.hang"),
                    isSelected: false,
                    tint: Color(hex: 0xC4A574)
                ) {
                    onHang()
                }
                .accessibilityLabel(L10n.string("region.bar.hang"))

                RegionBarIconButton(
                    systemName: "record.circle",
                    helpText: L10n.string("region.bar.record"),
                    isSelected: false,
                    tint: Color.red.opacity(0.95)
                ) {
                    onRecord()
                }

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
