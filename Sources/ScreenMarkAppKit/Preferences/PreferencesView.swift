import AppKit
import ScreenMarkCore
import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case annotate
    case cursorZoom
    case whiteboard
    case shortcuts

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .general: return L10n.string("prefs.tab.general")
        case .annotate: return L10n.string("prefs.tab.annotate")
        case .cursorZoom: return L10n.string("prefs.tab.cursor_zoom")
        case .whiteboard: return L10n.string("prefs.tab.whiteboard")
        case .shortcuts: return L10n.string("prefs.tab.shortcuts")
        }
    }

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
                            Text(tab.displayName)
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
        .frame(width: 700, height: 675)
    }
}

// MARK: - 标签 1：通用

private struct GeneralSettingsTab: View {
    @ObservedObject var controller: AppController
    @State private var hasScreenRecording = PermissionsService.shared.hasScreenRecordingPermission
    @State private var hasAccessibility = PermissionsService.shared.hasAccessibilityPermission

    var body: some View {
        Form {
            Section(L10n.string("prefs.general.section_behavior")) {
                Picker(L10n.string("prefs.general.language"), selection: $controller.settings.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                Toggle(L10n.string("prefs.general.launch_at_login"), isOn: $controller.settings.launchAtLogin)
                Toggle(L10n.string("prefs.general.show_toolbar"), isOn: $controller.settings.showFloatingToolbarByDefault)
                Toggle(L10n.string("prefs.general.auto_finish_after_region"), isOn: $controller.settings.autoFinishAnnotationAfterRegionCapture)
                Toggle(L10n.string("prefs.general.clear_on_exit"), isOn: $controller.settings.clearAnnotationsOnExit)
            }

            Section(L10n.string("prefs.general.section_screenshots")) {
                Toggle(L10n.string("prefs.general.auto_save_screenshots"), isOn: $controller.settings.autoSaveSessionScreenshots)
                HStack {
                    TextField(L10n.string("prefs.general.save_directory"), text: $controller.settings.screenshotDirectoryPath)
                    Button(L10n.string("prefs.general.choose_directory")) {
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

            Section(L10n.string("prefs.general.section_recording")) {
                Toggle(L10n.string("prefs.recording.system_audio"), isOn: $controller.settings.recordingCaptureSystemAudio)
                Toggle(L10n.string("prefs.recording.microphone"), isOn: $controller.settings.recordingCaptureMicrophone)
                Toggle(L10n.string("prefs.recording.show_cursor"), isOn: $controller.settings.recordingShowCursor)
                Toggle(L10n.string("prefs.recording.auto_copy_clipboard"), isOn: $controller.settings.recordingAutoCopyToClipboard)
                Picker(L10n.string("prefs.recording.fps"), selection: $controller.settings.recordingFPS) {
                    Text("24").tag(24)
                    Text("30").tag(30)
                    Text("60").tag(60)
                }
                HStack {
                    TextField(
                        L10n.string("prefs.recording.save_directory"),
                        text: Binding(
                            get: { controller.settings.recordingDirectoryPath ?? controller.settings.screenshotDirectoryPath },
                            set: { controller.settings.recordingDirectoryPath = $0 }
                        )
                    )
                    Button(L10n.string("prefs.general.choose_directory")) {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            controller.settings.recordingDirectoryPath = url.path
                        }
                    }
                }
            }

            Section(L10n.string("prefs.general.section_permissions")) {
                HStack {
                    Image(systemName: hasScreenRecording ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(hasScreenRecording ? .green : .orange)
                    VStack(alignment: .leading) {
                        Text(L10n.string("prefs.general.screen_recording_title"))
                            .fontWeight(.medium)
                        Text(L10n.string("prefs.general.screen_recording_desc"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !hasScreenRecording {
                        Button(L10n.string("prefs.general.reset_and_reauthorize")) {
                            PermissionsService.shared.resetStaleScreenRecordingEntryAndOpenSettings()
                        }
                    }
                    Button(hasScreenRecording ? L10n.string("prefs.general.granted") : L10n.string("prefs.general.open_system_settings")) {
                        PermissionsService.shared.requestScreenRecordingPermission()
                        PermissionsService.shared.openScreenRecordingSettings()
                    }
                }

                HStack {
                    Image(systemName: hasAccessibility ? "checkmark.circle.fill" : "info.circle.fill")
                        .foregroundStyle(hasAccessibility ? .green : .blue)
                    VStack(alignment: .leading) {
                        Text(L10n.string("prefs.general.accessibility_title"))
                            .fontWeight(.medium)
                        Text(L10n.string("prefs.general.accessibility_desc"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(hasAccessibility ? L10n.string("prefs.general.granted") : L10n.string("prefs.general.open_system_settings")) {
                        PermissionsService.shared.openAccessibilitySettings()
                    }
                }

                HStack(spacing: 12) {
                    Button(L10n.string("prefs.general.refresh_permissions")) {
                        Task { @MainActor in
                            hasScreenRecording = await PermissionsService.shared.probeScreenRecordingLive()
                            hasAccessibility = PermissionsService.shared.hasAccessibilityPermission
                        }
                    }
                    .font(.caption)

                    Button(L10n.string("prefs.general.relaunch_app")) {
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
            Section(L10n.string("prefs.annotate.section_colors")) {
                HStack(spacing: 14) {
                    Text(L10n.string("prefs.annotate.favorite_colors"))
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
                Toggle(L10n.string("prefs.annotate.random_gradient"), isOn: $controller.settings.useRandomGradient)
            }

            Section(L10n.string("prefs.annotate.section_brush_text")) {
                Picker(L10n.string("prefs.annotate.default_tool"), selection: $controller.settings.defaultTool) {
                    ForEach(DrawingTool.allCases.filter { $0 != .eraser && $0 != .select }) { tool in
                        Text(L10n.format("prefs.annotate.tool_option", tool.displayName, tool.shortcutHint)).tag(tool)
                    }
                }
                SliderRow(title: L10n.string("prefs.annotate.stroke_width"), value: $controller.settings.strokeWidth, range: 1.5...28, suffix: "pt")
                SliderRow(title: L10n.string("prefs.annotate.highlighter_width"), value: $controller.settings.highlighterWidth, range: 8...64, suffix: "pt")
                SliderRow(title: L10n.string("prefs.annotate.highlighter_opacity"), value: $controller.settings.highlighterOpacity, range: 0.15...0.75, format: "%.2f")
                SliderRow(title: L10n.string("prefs.annotate.shape_fill_opacity"), value: $controller.settings.shapeFillOpacity, range: 0.1...0.65, format: "%.2f")
                SliderRow(title: L10n.string("prefs.annotate.text_font_size"), value: $controller.settings.textFontSize, range: 14...72, suffix: "pt")
            }

            Section(L10n.string("prefs.annotate.section_auto_erase")) {
                Toggle(L10n.string("prefs.annotate.auto_erase_toggle"), isOn: $controller.settings.autoEraseEnabled)
                SliderRow(title: L10n.string("prefs.annotate.auto_erase_delay"), value: $controller.settings.autoEraseDelaySeconds, range: 1.0...12.0, suffix: L10n.string("prefs.annotate.seconds_suffix"), format: "%.1f")
                Picker(L10n.string("prefs.annotate.pass_through_modifier"), selection: $controller.settings.passThroughModifier) {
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
            Section(L10n.string("prefs.cursor.section_highlight")) {
                Picker(L10n.string("prefs.cursor.shape"), selection: $controller.settings.cursorShape) {
                    ForEach(CursorHighlightShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                Picker(L10n.string("prefs.cursor.trigger_mode"), selection: $controller.settings.cursorTriggerMode) {
                    ForEach(CursorTriggerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                HStack {
                    ColorPicker(
                        L10n.string("prefs.cursor.fill_color"),
                        selection: Binding(
                            get: { controller.settings.cursorColor.swiftUIColor },
                            set: { controller.settings.cursorColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                    Spacer()
                    ColorPicker(
                        L10n.string("prefs.cursor.border_color"),
                        selection: Binding(
                            get: { controller.settings.cursorBorderColor.swiftUIColor },
                            set: { controller.settings.cursorBorderColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                }
                SliderRow(title: L10n.string("prefs.cursor.diameter"), value: $controller.settings.cursorSize, range: 24...160, suffix: "px")
                SliderRow(title: L10n.string("prefs.cursor.fill_opacity"), value: $controller.settings.cursorOpacity, range: 0.1...0.9, format: "%.2f")
                SliderRow(title: L10n.string("prefs.cursor.border_width"), value: $controller.settings.cursorBorderWidth, range: 0...8, suffix: "px", format: "%.1f")
                Toggle(L10n.string("prefs.cursor.click_ripple"), isOn: $controller.settings.cursorClickAnimationEnabled)
            }

            Section(L10n.string("prefs.cursor.section_spotlight")) {
                Picker(L10n.string("prefs.cursor.spotlight_shape"), selection: $controller.settings.spotlightShape) {
                    ForEach(SpotlightShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                SliderRow(title: L10n.string("prefs.cursor.spotlight_radius"), value: $controller.settings.spotlightRadius, range: 50...380, suffix: "px")
                SliderRow(title: L10n.string("prefs.cursor.spotlight_dim"), value: $controller.settings.spotlightDimOpacity, range: 0.25...0.92, format: "%.2f")
                SliderRow(title: L10n.string("prefs.cursor.spotlight_feather"), value: $controller.settings.spotlightFeather, range: 0...48, suffix: "px")
            }

            Section(L10n.string("prefs.cursor.section_zoom")) {
                Picker(L10n.string("prefs.cursor.lens_shape"), selection: $controller.settings.zoomShape) {
                    ForEach(MagnifierShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                SliderRow(title: L10n.string("prefs.cursor.zoom_level"), value: $controller.settings.zoomLevel, range: 1.5...4.5, suffix: "×", format: "%.1f")
                SliderRow(title: L10n.string("prefs.cursor.lens_size"), value: $controller.settings.zoomLensSize, range: 140...480, suffix: "px")
                Toggle(L10n.string("prefs.cursor.show_crosshair"), isOn: $controller.settings.zoomShowCrosshair)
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
            Section(L10n.string("prefs.whiteboard.section_appearance")) {
                Picker(L10n.string("prefs.whiteboard.theme"), selection: $controller.settings.whiteboardTheme) {
                    ForEach(WhiteboardTheme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }

                if controller.settings.whiteboardTheme == .custom {
                    ColorPicker(
                        L10n.string("prefs.whiteboard.custom_color"),
                        selection: Binding(
                            get: { controller.settings.whiteboardCustomColor.swiftUIColor },
                            set: { controller.settings.whiteboardCustomColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                }

                Picker(L10n.string("prefs.whiteboard.pattern"), selection: $controller.settings.whiteboardPattern) {
                    ForEach(WhiteboardPattern.allCases) { pattern in
                        Text(pattern.displayName).tag(pattern)
                    }
                }

                SliderRow(title: L10n.string("prefs.whiteboard.opacity"), value: $controller.settings.whiteboardOpacity, range: 0.5...1.0, format: "%.2f")
            }

            Section(L10n.string("prefs.whiteboard.section_preview")) {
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
                    Text(L10n.format("prefs.whiteboard.preview_text", controller.settings.whiteboardTheme.displayName, controller.settings.whiteboardPattern.displayName))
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
    @State private var conflictMessage: String?

    var body: some View {
        Form {
            if let conflictMessage {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(conflictMessage)
                            .font(.callout)
                            .foregroundStyle(.primary)
                        Spacer()
                        Button {
                            self.conflictMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section(L10n.string("prefs.shortcuts.section_global")) {
                ForEach(GlobalHotKeyAction.allCases) { action in
                    HStack {
                        Text(action.displayName)
                        if controller.hotKeyConflicts.contains(action) {
                            Text(L10n.string("prefs.shortcuts.conflict_badge"))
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
                            onStartRecording: {
                                conflictMessage = nil
                                recordingAction = action
                            },
                            onRecorded: { newCombo in
                                if let conflicting = controller.settings.conflictingAction(for: newCombo, excluding: action) {
                                    conflictMessage = L10n.format(
                                        "prefs.shortcuts.duplicate_conflict",
                                        newCombo.displayString,
                                        conflicting.displayName
                                    )
                                    recordingAction = nil
                                } else {
                                    conflictMessage = nil
                                    controller.settings.shortcuts[action] = newCombo
                                    recordingAction = nil
                                }
                            },
                            onCancel: { recordingAction = nil }
                        )
                    }
                }
            }

            Section {
                HStack {
                    Text(L10n.string("prefs.shortcuts.inline_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.string("prefs.shortcuts.reset_defaults")) {
                        conflictMessage = nil
                        recordingAction = nil
                        controller.resetShortcutsToDefaults()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: recordingAction) { oldValue, newValue in
            if oldValue == nil && newValue != nil {
                controller.suspendGlobalHotKeys()
            } else if oldValue != nil && newValue == nil {
                controller.resumeGlobalHotKeys()
            }
        }
        .onDisappear {
            if recordingAction != nil {
                recordingAction = nil
                controller.resumeGlobalHotKeys()
            }
        }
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
            Text(isRecording ? L10n.string("prefs.shortcuts.press_keys") : combo.displayString)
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
        v.isRecordingActive = isActive
        v.onRecorded = onRecorded
        v.onCancel = onCancel
        return v
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.isRecordingActive = isActive
        nsView.onRecorded = onRecorded
        nsView.onCancel = onCancel
        if isActive {
            nsView.window?.makeFirstResponder(nsView)
        }
    }

    final class KeyCaptureNSView: NSView {
        var isRecordingActive: Bool = false
        var onRecorded: ((KeyCombo) -> Void)?
        var onCancel: (() -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func resignFirstResponder() -> Bool {
            if isRecordingActive {
                isRecordingActive = false
                DispatchQueue.main.async { [weak self] in
                    self?.onCancel?()
                }
            }
            return super.resignFirstResponder()
        }

        override func keyDown(with event: NSEvent) {
            guard isRecordingActive else { return }
            if event.keyCode == 53 { // Esc 取消录制
                isRecordingActive = false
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
            isRecordingActive = false
            onRecorded?(KeyCombo(keyCode: code, modifiers: mods))
        }
    }
}
