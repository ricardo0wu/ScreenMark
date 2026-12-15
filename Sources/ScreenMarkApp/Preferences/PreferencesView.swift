import AppKit
import ScreenMarkCore
import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case annotate = "Annotate"
    case cursorZoom = "Cursor & Zoom"
    case whiteboard = "Whiteboard"
    case shortcuts = "Shortcuts"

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
        .frame(width: 700, height: 560)
    }
}

// MARK: - Tab 1: General

private struct GeneralSettingsTab: View {
    @ObservedObject var controller: AppController
    @State private var hasScreenRecording = PermissionsService.shared.hasScreenRecordingPermission
    @State private var hasAccessibility = PermissionsService.shared.hasAccessibilityPermission

    var body: some View {
        Form {
            Section("Behavior") {
                Toggle("Launch ScreenMark at login", isOn: $controller.settings.launchAtLogin)
                Toggle("Show floating toolbar when annotating", isOn: $controller.settings.showFloatingToolbarByDefault)
                Toggle("Clear screen annotations when exiting annotation mode", isOn: $controller.settings.clearAnnotationsOnExit)
            }

            Section("Session Screenshots") {
                Toggle("Auto-save PNG when ending an annotation session", isOn: $controller.settings.autoSaveSessionScreenshots)
                HStack {
                    TextField("Save folder", text: $controller.settings.screenshotDirectoryPath)
                    Button("Choose…") {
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

            Section("macOS Permissions") {
                HStack {
                    Image(systemName: hasScreenRecording ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(hasScreenRecording ? .green : .orange)
                    VStack(alignment: .leading) {
                        Text("Screen Recording")
                            .fontWeight(.medium)
                        Text("Required for Zoom Magnifier and full-screen composite screenshots.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(hasScreenRecording ? "Granted" : "Open Settings") {
                        PermissionsService.shared.requestScreenRecordingPermission()
                        PermissionsService.shared.openScreenRecordingSettings()
                    }
                }

                HStack {
                    Image(systemName: hasAccessibility ? "checkmark.circle.fill" : "info.circle.fill")
                        .foregroundStyle(hasAccessibility ? .green : .blue)
                    VStack(alignment: .leading) {
                        Text("Accessibility (Optional)")
                            .fontWeight(.medium)
                        Text("Enables global click ripple animation and Fn pass-through while other apps are focused.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(hasAccessibility ? "Granted" : "Open Settings") {
                        PermissionsService.shared.openAccessibilitySettings()
                    }
                }

                Button("Refresh Permission Status") {
                    hasScreenRecording = PermissionsService.shared.hasScreenRecordingPermission
                    hasAccessibility = PermissionsService.shared.hasAccessibilityPermission
                }
                .font(.caption)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            hasScreenRecording = PermissionsService.shared.hasScreenRecordingPermission
            hasAccessibility = PermissionsService.shared.hasAccessibilityPermission
        }
    }
}

// MARK: - Tab 2: Annotate

private struct AnnotateSettingsTab: View {
    @ObservedObject var controller: AppController

    var body: some View {
        Form {
            Section("Colors & Gradients") {
                HStack(spacing: 14) {
                    Text("Favorite Colors (Keys 1–5)")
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
                Toggle("Random Gradient Color Mode (Key 6)", isOn: $controller.settings.useRandomGradient)
            }

            Section("Tools & Stroke") {
                Picker("Default Tool", selection: $controller.settings.defaultTool) {
                    ForEach(DrawingTool.allCases.filter { $0 != .eraser }) { tool in
                        Text("\(tool.displayName) (\(tool.shortcutHint))").tag(tool)
                    }
                }
                SliderRow(title: "Pen / Shape Width", value: $controller.settings.strokeWidth, range: 1.5...24, suffix: "pt")
                SliderRow(title: "Highlighter Width", value: $controller.settings.highlighterWidth, range: 10...48, suffix: "pt")
                SliderRow(title: "Highlighter Opacity", value: $controller.settings.highlighterOpacity, range: 0.15...0.75, format: "%.2f")
                SliderRow(title: "Filled Shape Opacity (Option)", value: $controller.settings.shapeFillOpacity, range: 0.1...0.65, format: "%.2f")
                SliderRow(title: "Text Font Size", value: $controller.settings.textFontSize, range: 14...64, suffix: "pt")
            }

            Section("Auto-Erase & Pass-Through") {
                Toggle("Auto-Erase annotations after drawing", isOn: $controller.settings.autoEraseEnabled)
                SliderRow(title: "Auto-Erase Delay", value: $controller.settings.autoEraseDelaySeconds, range: 1.0...12.0, suffix: "s", format: "%.1f")
                Picker("Interactive Pass-Through Key", selection: $controller.settings.passThroughModifier) {
                    ForEach(PassThroughModifier.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tab 3: Cursor, Spotlight & Zoom

private struct CursorAndZoomSettingsTab: View {
    @ObservedObject var controller: AppController

    var body: some View {
        Form {
            Section("Cursor Highlight") {
                Picker("Shape", selection: $controller.settings.cursorShape) {
                    ForEach(CursorHighlightShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                Picker("Trigger Mode", selection: $controller.settings.cursorTriggerMode) {
                    ForEach(CursorTriggerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                HStack {
                    ColorPicker(
                        "Fill Color",
                        selection: Binding(
                            get: { controller.settings.cursorColor.swiftUIColor },
                            set: { controller.settings.cursorColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                    Spacer()
                    ColorPicker(
                        "Border Color",
                        selection: Binding(
                            get: { controller.settings.cursorBorderColor.swiftUIColor },
                            set: { controller.settings.cursorBorderColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                }
                SliderRow(title: "Halo Size", value: $controller.settings.cursorSize, range: 24...160, suffix: "px")
                SliderRow(title: "Fill Opacity", value: $controller.settings.cursorOpacity, range: 0.1...0.9, format: "%.2f")
                SliderRow(title: "Border Width", value: $controller.settings.cursorBorderWidth, range: 0...8, suffix: "px", format: "%.1f")
                Toggle("Click ripple pulse animation", isOn: $controller.settings.cursorClickAnimationEnabled)
            }

            Section("Spotlight") {
                Picker("Cutout Shape", selection: $controller.settings.spotlightShape) {
                    ForEach(SpotlightShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                SliderRow(title: "Spotlight Radius", value: $controller.settings.spotlightRadius, range: 50...380, suffix: "px")
                SliderRow(title: "Background Dim Opacity", value: $controller.settings.spotlightDimOpacity, range: 0.25...0.92, format: "%.2f")
                SliderRow(title: "Edge Softness", value: $controller.settings.spotlightFeather, range: 0...48, suffix: "px")
            }

            Section("Zoom Magnifier") {
                Picker("Lens Shape", selection: $controller.settings.zoomShape) {
                    ForEach(MagnifierShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                SliderRow(title: "Zoom Factor", value: $controller.settings.zoomLevel, range: 1.5...4.5, suffix: "x", format: "%.1f")
                SliderRow(title: "Lens Size", value: $controller.settings.zoomLensSize, range: 140...480, suffix: "px")
                Toggle("Show center crosshair", isOn: $controller.settings.zoomShowCrosshair)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tab 4: Whiteboard

private struct WhiteboardSettingsTab: View {
    @ObservedObject var controller: AppController

    var body: some View {
        Form {
            Section("Canvas Appearance") {
                Picker("Theme", selection: $controller.settings.whiteboardTheme) {
                    ForEach(WhiteboardTheme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }

                if controller.settings.whiteboardTheme == .custom {
                    ColorPicker(
                        "Custom Background Color",
                        selection: Binding(
                            get: { controller.settings.whiteboardCustomColor.swiftUIColor },
                            set: { controller.settings.whiteboardCustomColor = RGBAColor(nsColor: NSColor($0)) }
                        ),
                        supportsOpacity: false
                    )
                }

                Picker("Background Pattern", selection: $controller.settings.whiteboardPattern) {
                    ForEach(WhiteboardPattern.allCases) { pattern in
                        Text(pattern.displayName).tag(pattern)
                    }
                }

                SliderRow(title: "Canvas Opacity", value: $controller.settings.whiteboardOpacity, range: 0.5...1.0, format: "%.2f")
            }

            Section("Preview") {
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
                    Text("Whiteboard Preview — \(controller.settings.whiteboardPattern.displayName)")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(controller.settings.whiteboardTheme.isDark ? Color.white : Color.black.opacity(0.7))
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tab 5: Shortcuts

private struct ShortcutsSettingsTab: View {
    @ObservedObject var controller: AppController
    @State private var recordingAction: GlobalHotKeyAction?

    var body: some View {
        Form {
            Section("Global Shortcuts (Click to Record)") {
                ForEach(GlobalHotKeyAction.allCases) { action in
                    HStack {
                        Text(action.displayName)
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
                    Text("In-annotation keys: F/H/L/A/R/C/T/E tools · 1–5 colors · 6 gradient · W whiteboard · / cheatsheet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset Defaults") {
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
            Text(isRecording ? "Press keys…" : combo.displayString)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(minWidth: 94)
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
            if event.keyCode == 53 { // Escape cancels recording
                onCancel?()
                return
            }
            var mods: ModifierFlagsModel = []
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            if event.modifierFlags.contains(.option)  { mods.insert(.option) }
            if event.modifierFlags.contains(.shift)   { mods.insert(.shift) }
            if event.modifierFlags.contains(.command) { mods.insert(.command) }
            guard !mods.isEmpty else { return }
            onRecorded?(KeyCombo(keyCode: UInt32(event.keyCode), modifiers: mods))
        }
    }
}
