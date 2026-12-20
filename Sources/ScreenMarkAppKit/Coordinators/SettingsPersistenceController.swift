import Foundation
import ScreenMarkCore

/// Classifies `AppSettings` diffs by side-effect domain so updates only trigger
/// the exact subsystems affected, and handles debounced + flush-on-terminate persistence.
public struct SettingsChangeSet: Equatable, Sendable {
    public let languageChanged: Bool
    public let shortcutsChanged: Bool
    public let launchAtLoginChanged: Bool
    public let monitorsChanged: Bool
    public let annotationAppearanceChanged: Bool
    public let cursorAppearanceChanged: Bool

    public init(from old: AppSettings, to new: AppSettings) {
        self.languageChanged = old.language != new.language
        self.shortcutsChanged = old.shortcuts != new.shortcuts
        self.launchAtLoginChanged = old.launchAtLogin != new.launchAtLogin
        self.monitorsChanged =
            old.passThroughModifier != new.passThroughModifier ||
            old.cursorClickAnimationEnabled != new.cursorClickAnimationEnabled ||
            old.cursorTriggerMode != new.cursorTriggerMode
        self.annotationAppearanceChanged =
            old.whiteboardTheme != new.whiteboardTheme ||
            old.whiteboardCustomColor != new.whiteboardCustomColor ||
            old.whiteboardOpacity != new.whiteboardOpacity ||
            old.whiteboardPattern != new.whiteboardPattern ||
            old.shapeFillOpacity != new.shapeFillOpacity ||
            old.highlighterOpacity != new.highlighterOpacity ||
            old.autoEraseEnabled != new.autoEraseEnabled ||
            old.autoEraseDelaySeconds != new.autoEraseDelaySeconds
        self.cursorAppearanceChanged =
            old.cursorShape != new.cursorShape ||
            old.cursorColor != new.cursorColor ||
            old.cursorBorderColor != new.cursorBorderColor ||
            old.cursorSize != new.cursorSize ||
            old.cursorOpacity != new.cursorOpacity ||
            old.cursorBorderWidth != new.cursorBorderWidth ||
            old.cursorTriggerMode != new.cursorTriggerMode ||
            old.cursorClickAnimationEnabled != new.cursorClickAnimationEnabled ||
            old.cursorIdleFadeDelay != new.cursorIdleFadeDelay ||
            old.spotlightShape != new.spotlightShape ||
            old.spotlightRadius != new.spotlightRadius ||
            old.spotlightDimOpacity != new.spotlightDimOpacity ||
            old.spotlightFeather != new.spotlightFeather ||
            old.zoomLevel != new.zoomLevel ||
            old.zoomLensSize != new.zoomLensSize ||
            old.zoomShape != new.zoomShape ||
            old.zoomShowCrosshair != new.zoomShowCrosshair
    }
}

@MainActor
public final class SettingsPersistenceController {
    private let defaults: UserDefaults
    private let debounceMilliseconds: Int
    private nonisolated(unsafe) var saveTask: Task<Void, Never>?
    private var pendingSettings: AppSettings?

    public init(defaults: UserDefaults = .standard, debounceMilliseconds: Int = 300) {
        self.defaults = defaults
        self.debounceMilliseconds = debounceMilliseconds
    }

    deinit {
        saveTask?.cancel()
    }

    public func scheduleSave(_ settings: AppSettings) {
        pendingSettings = settings
        saveTask?.cancel()
        let delay = debounceMilliseconds
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    public func flush() {
        saveTask?.cancel()
        saveTask = nil
        if let settings = pendingSettings {
            pendingSettings = nil
            settings.save(to: defaults)
        }
    }
}
