import AppKit
import ScreenMarkCore
import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case annotate = "屏幕标注"
    case cursorZoom = "光标与放大镜"
    case whiteboard = "白板"
    case shortcuts = "快捷键"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .annotate: return "pencil.tip"
        case .cursorZoom: return "cursorarrow.rays"
        case .whiteboard: return "rectangle.on.rectangle"
        case .shortcuts: return "keyboard"
        }
    }
}

struct PreferencesView: View {
    @ObservedObject var controller: AppController
    @State private var selectedTab: SettingsTab = .general

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 12, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? Color.white : Color(nsColor: .labelColor))
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor).opacity(0.75))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSelected ? Color.clear : Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            Group {
                switch selectedTab {
                case .general:
                    GeneralSettingsTab(controller: controller)
                case .annotate:
                    AnnotateSettingsTab(controller: controller)
                case .cursorZoom:
                    CursorAndZoomSettingsTab(controller: controller)
                case .whiteboard:
                    WhiteboardSettingsTab(controller: controller)
                case .shortcuts:
                    ShortcutsSettingsTab(controller: controller)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 700, height: 600)
    }
}

// MARK: - 标签 1：通用

private struct GeneralSettingsTab: View {
    @ObservedObject var controller: AppController
    @State private var hasScreenRecording = PermissionsService.shared.hasScreenRecordingPermission
    @State private var hasAccessibility = PermissionsService.shared.hasAccessibilityPermission

    var body: some View {
        Form {
            Section("常规行为") {
                Toggle("开机自动启动 ScreenMark", isOn: $controller.settings.launchAtLogin)
                Toggle("进入标注时默认显示顶部悬浮工具条", isOn: $controller.settings.showFloatingToolbarByDefault)
                Toggle("框选截图原位悬浮后，自动退出标注并清空临时画布", isOn: $controller.settings.autoFinishAnnotationAfterRegionCapture)
                Toggle("手动退出屏幕标注时自动清空画布内容", isOn: $controller.settings.clearAnnotationsOnExit)
            }

            Section("标注截图保存") {
                Toggle("结束标注会话时自动保存 PNG 截图", isOn: $controller.settings.autoSaveSessionScreenshots)
                HStack {
                    TextField("保存目录", text: $controller.settings.screenshotDirectoryPath)
                    Button("选择目录…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            controller.settings.screenshotDirectoryPath = url.path
                        }
                    }
                }
            }

            Section("macOS 系统权限") {
                HStack {
                    Image(systemName: hasScreenRecording ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(hasScreenRecording ? .green : .orange)
                    VStack(alignment: .leading) {
                        Text("录屏与系统录音")
                            .fontWeight(.medium)
                        Text("用于框选截图、全屏截图与放大镜。版本更新后如已勾选仍提示无权限，请点右侧「重置并重新授权」。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !hasScreenRecording {
                        Button("重置并重新授权") {
                            PermissionsService.shared.resetStaleScreenRecordingEntryAndOpenSettings()
                        }
                    }
                    Button(hasScreenRecording ? "已授权" : "前往系统设置") {
                        PermissionsService.shared.requestScreenRecordingPermission()
                        PermissionsService.shared.openScreenRecordingSettings()
                    }
                }

                HStack {
                    Image(systemName: hasAccessibility ? "checkmark.circle.fill" : "info.circle.fill")
                        .foregroundStyle(hasAccessibility ? .green : .blue)
                    VStack(alignment: .leading) {
                        Text("辅助功能（可选）")
                            .fontWeight(.medium)
                        Text("用于在操作其他应用时显示鼠标点击波纹及 Fn 临时穿透。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(hasAccessibility ? "已授权" : "前往系统设置") {
                        PermissionsService.shared.openAccessibilitySettings()
                    }
                }

                HStack(spacing: 12) {
                    Button("刷新权限状态") {
                        Task { @MainActor in
                            hasScreenRecording = await PermissionsService.shared.probeScreenRecordingLive()
                            hasAccessibility = PermissionsService.shared.hasAccessibilityPermission
                        }
                    }
                    .font(.caption)

                    Button("重启 ScreenMark 使权限生效") {
                        PermissionsService.shared.relaunchApp()
                    }
                    .font(.caption)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            hasAccessibility = PermissionsService.shared.hasAccessibilityPermission
            Task { @MainActor in
                hasScreenRecording = await PermissionsService.shared.probeScreenRecordingLive()
            }
        }
    }
}

// MARK: - 标签 2：屏幕标注

private struct AnnotateSettingsTab: View {
    @ObservedObject var controller: AppController

    var body: some View {
        Form {
            Section("色彩与渐变") {
                HStack(spacing: 14) {
                    Text("常用颜色（数字键 1–5）")
                    Spacer()
                    ForEach(0..<controller.settings.favoriteColors.count, id: \.self) { idx in
                        ColorPicker(
                            "",
                            selection: Binding(
                                get: { controller.settings.favoriteColors[idx].swiftUIColor },
                                set: { newColor in
                                    controller.settings.favoriteColors[idx] = RGBAColor(nsColor: NSColor(newColor))
                                }
                            ),
                            supportsOpacity: false
                        )
                        .labelsHidden()
                    }
                }
                Toggle("随机渐变色模式（数字键 6）", isOn: $controller.settings.useRandomGradient)
            }

            Section("画笔与文字") {
                Picker("默认工具", selection: $controller.settings.defaultTool) {
                    ForEach(DrawingTool.allCases.filter { $0 != .eraser && $0 != .select }) { tool in
                        Text("\(tool.displayName)（\(tool.shortcutHint)）").tag(tool)
                    }
                }
                SliderRow(title: "画笔 / 图形线宽", value: $controller.settings.strokeWidth, range: 1.5...28, suffix: "pt")
                SliderRow(title: "荧光笔宽度", value: $controller.settings.highlighterWidth, range: 8...64, suffix: "pt")
                SliderRow(title: "荧光笔不透明度", value: $controller.settings.highlighterOpacity, range: 0.15...0.75, format: "%.2f")
                SliderRow(title: "填充图形不透明度（按住 Option）", value: $controller.settings.shapeFillOpacity, range: 0.1...0.65, format: "%.2f")
                SliderRow(title: "文字字号", value: $controller.settings.textFontSize, range: 14...72, suffix: "pt")
            }

            Section("自动擦除与交互穿透") {
                Toggle("绘制后自动淡出擦除", isOn: $controller.settings.autoEraseEnabled)
                SliderRow(title: "自动擦除延时", value: $controller.settings.autoEraseDelaySeconds, range: 1.0...12.0, suffix: "秒", format: "%.1f")
                Picker("交互穿透触发键", selection: $controller.settings.passThroughModifier) {
                    ForEach(PassThroughModifier.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 标签 3：光标与放大镜

private struct CursorAndZoomSettingsTab: View {
    @ObservedObject var controller: AppController

    var body: some View {
        Form {
            Section("鼠标高亮光环") {
                Picker("光环形状", selection: $controller.settings.cursorShape) {
                    ForEach(CursorHighlightShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                Picker("显示模式", selection: $controller.settings.cursorTriggerMode) {
                    ForEach(CursorTriggerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                HStack {
                    ColorPicker(
                        "填充颜色",
                        selection: Binding(
                            get: { controller.settings.cursorColor.swiftUIColor },
                            set: { controller.settings.cursorColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                    Spacer()
                    ColorPicker(
                        "描边颜色",
                        selection: Binding(
                            get: { controller.settings.cursorBorderColor.swiftUIColor },
                            set: { controller.settings.cursorBorderColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                }
                SliderRow(title: "光环直径", value: $controller.settings.cursorSize, range: 24...160, suffix: "px")
                SliderRow(title: "填充不透明度", value: $controller.settings.cursorOpacity, range: 0.1...0.9, format: "%.2f")
                SliderRow(title: "描边宽度", value: $controller.settings.cursorBorderWidth, range: 0...8, suffix: "px", format: "%.1f")
                Toggle("鼠标点击脉冲波纹动效", isOn: $controller.settings.cursorClickAnimationEnabled)
            }

            Section("聚光灯 Spotlight") {
                Picker("视窗形状", selection: $controller.settings.spotlightShape) {
                    ForEach(SpotlightShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                SliderRow(title: "聚光灯半径", value: $controller.settings.spotlightRadius, range: 50...380, suffix: "px")
                SliderRow(title: "周边压暗深度", value: $controller.settings.spotlightDimOpacity, range: 0.25...0.92, format: "%.2f")
                SliderRow(title: "边缘羽化", value: $controller.settings.spotlightFeather, range: 0...48, suffix: "px")
            }

            Section("屏幕放大镜 Zoom") {
                Picker("镜头形状", selection: $controller.settings.zoomShape) {
                    ForEach(MagnifierShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                SliderRow(title: "放大倍率", value: $controller.settings.zoomLevel, range: 1.5...4.5, suffix: "×", format: "%.1f")
                SliderRow(title: "镜头尺寸", value: $controller.settings.zoomLensSize, range: 140...480, suffix: "px")
                Toggle("显示中心十字准星", isOn: $controller.settings.zoomShowCrosshair)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 标签 4：白板

private struct WhiteboardSettingsTab: View {
    @ObservedObject var controller: AppController

    var body: some View {
        Form {
            Section("画布外观") {
                Picker("白板主题", selection: $controller.settings.whiteboardTheme) {
                    ForEach(WhiteboardTheme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }

                if controller.settings.whiteboardTheme == .custom {
                    ColorPicker(
                        "自定义背景色",
                        selection: Binding(
                            get: { controller.settings.whiteboardCustomColor.swiftUIColor },
                            set: { controller.settings.whiteboardCustomColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                }

                Picker("背景底纹", selection: $controller.settings.whiteboardPattern) {
                    ForEach(WhiteboardPattern.allCases) { pattern in
                        Text(pattern.displayName).tag(pattern)
                    }
                }

                SliderRow(title: "画布不透明度", value: $controller.settings.whiteboardOpacity, range: 0.5...1.0, format: "%.2f")
            }

            Section("实时预览") {
                let bg = controller.settings.whiteboardTheme
                    .backgroundColor(customColor: controller.settings.whiteboardCustomColor)
                    .withAlpha(controller.settings.whiteboardOpacity)
                    .swiftUIColor
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(bg)
                        .frame(height: 110)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.secondary.opacity(0.3), lineWidth: 1)
                        )
                    Text("白板预览 — \(controller.settings.whiteboardTheme.displayName)（\(controller.settings.whiteboardPattern.displayName)）")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(controller.settings.whiteboardTheme.isDark ? Color.white : Color.black.opacity(0.7))
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 标签 5：快捷键

private struct ShortcutsSettingsTab: View {
    @ObservedObject var controller: AppController
    @State private var recordingAction: GlobalHotKeyAction?

    var body: some View {
        Form {
            Section("全局快捷键（点击右侧按钮直接录制）") {
                ForEach(GlobalHotKeyAction.allCases) { action in
                    HStack {
                        Text(action.displayName)
                        if controller.hotKeyConflicts.contains(action) {
                            Text("已被占用，请点击改键")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.15), in: Capsule())
                        }
                        Spacer()
                        ShortcutRecorderButton(
                            combo: controller.settings.shortcut(for: action),
                            isRecording: recordingAction == action,
                            onStartRecording: { recordingAction = action },
                            onRecorded: { newCombo in
                                controller.settings.shortcuts[action] = newCombo
                                recordingAction = nil
                            },
                            onCancel: { recordingAction = nil }
                        )
                    }
                }
            }

            Section {
                HStack {
                    Text("画屏中单键：V 移动 · F/H/L/A/R/C/M/T/E 工具 · S 全屏截图 · X 框选截图 · 1–6 颜色 · W 白板")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认快捷键") {
                        controller.resetShortcutsToDefaults()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var suffix: String = ""
    var format: String = "%.0f"

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Slider(value: $value, in: range)
                .frame(width: 190)
            Text(String(format: format, value) + suffix)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .trailing)
        }
    }
}

private struct ShortcutRecorderButton: View {
    let combo: KeyCombo
    let isRecording: Bool
    let onStartRecording: () -> Void
    let onRecorded: (KeyCombo) -> Void
    let onCancel: () -> Void

    var body: some View {
        Button {
            if isRecording {
                onCancel()
            } else {
                onStartRecording()
            }
        } label: {
            Text(isRecording ? "请按下组合键…" : combo.displayString)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(minWidth: 108)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isRecording ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isRecording ? Color.accentColor : Color.clear, lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
        .background(
            ShortcutKeyCaptureRepresentable(isActive: isRecording, onRecorded: onRecorded, onCancel: onCancel)
                .frame(width: 0, height: 0)
        )
    }
}

private struct ShortcutKeyCaptureRepresentable: NSViewRepresentable {
    let isActive: Bool
    let onRecorded: (KeyCombo) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let v = KeyCaptureNSView()
        v.onRecorded = onRecorded
        v.onCancel = onCancel
        return v
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.onRecorded = onRecorded
        nsView.onCancel = onCancel
        if isActive {
            nsView.window?.makeFirstResponder(nsView)
        }
    }

    final class KeyCaptureNSView: NSView {
        var onRecorded: ((KeyCombo) -> Void)?
        var onCancel: (() -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { // Esc 取消录制
                onCancel?()
                return
            }
            var mods: ModifierFlagsModel = []
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            if event.modifierFlags.contains(.option)  { mods.insert(.option) }
            if event.modifierFlags.contains(.shift)   { mods.insert(.shift) }
            if event.modifierFlags.contains(.command) { mods.insert(.command) }
            let code = UInt32(event.keyCode)
            guard !mods.isEmpty || KeyCombo.isFunctionKeyCode(code) else { return }
            onRecorded?(KeyCombo(keyCode: code, modifiers: mods))
        }
    }
}
