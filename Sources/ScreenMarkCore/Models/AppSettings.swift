import Foundation

public enum CursorHighlightShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case circle
    case squircle
    case rhombus

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .circle: return L10n.string("cursor_shape.circle")
        case .squircle: return L10n.string("cursor_shape.squircle")
        case .rhombus: return L10n.string("cursor_shape.rhombus")
        }
    }
}

public enum CursorTriggerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case always
    case whileMoving
    case onClick

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .always: return L10n.string("cursor_trigger.always")
        case .whileMoving: return L10n.string("cursor_trigger.while_moving")
        case .onClick: return L10n.string("cursor_trigger.on_click")
        }
    }
}

public enum SpotlightShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case circle
    case squircle
    case rectangle

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .circle: return L10n.string("spotlight_shape.circle")
        case .squircle: return L10n.string("spotlight_shape.squircle")
        case .rectangle: return L10n.string("spotlight_shape.rectangle")
        }
    }
}

public enum MagnifierShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case circle
    case roundedRectangle

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .circle: return L10n.string("magnifier_shape.circle")
        case .roundedRectangle: return L10n.string("magnifier_shape.rounded_rectangle")
        }
    }
}

public enum WhiteboardTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case white
    case blackboard
    case warmPaper
    case custom

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .white: return L10n.string("whiteboard_theme.white")
        case .blackboard: return L10n.string("whiteboard_theme.blackboard")
        case .warmPaper: return L10n.string("whiteboard_theme.warm_paper")
        case .custom: return L10n.string("whiteboard_theme.custom")
        }
    }

    public func backgroundColor(customColor: RGBAColor) -> RGBAColor {
        switch self {
        case .white: return RGBAColor(hex: 0xFFFFFF)
        case .blackboard: return RGBAColor(hex: 0x16191F)
        case .warmPaper: return RGBAColor(hex: 0xFAF6EE)
        case .custom: return customColor
        }
    }

    public var isDark: Bool {
        self == .blackboard
    }
}

public enum WhiteboardPattern: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case dots
    case grid

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .none: return L10n.string("whiteboard_pattern.none")
        case .dots: return L10n.string("whiteboard_pattern.dots")
        case .grid: return L10n.string("whiteboard_pattern.grid")
        }
    }
}

public enum PassThroughModifier: String, Codable, CaseIterable, Identifiable, Sendable {
    case fnKey
    case capsLock
    case disabled

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .fnKey: return L10n.string("passthrough_modifier.fn_key")
        case .capsLock: return L10n.string("passthrough_modifier.caps_lock")
        case .disabled: return L10n.string("passthrough_modifier.disabled")
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 4

    public let schemaVersion: Int

    // General
    public var language: AppLanguage
    public var launchAtLogin: Bool
    public var showFloatingToolbarByDefault: Bool
    public var clearAnnotationsOnExit: Bool
    public var autoFinishAnnotationAfterRegionCapture: Bool
    public var autoSaveSessionScreenshots: Bool
    public var screenshotDirectoryPath: String
    public var clotheslineCollapsed: Bool

    // Region screen recording
    public var recordingCaptureSystemAudio: Bool
    public var recordingCaptureMicrophone: Bool
    public var recordingShowCursor: Bool
    public var recordingFPS: Int
    public var recordingDirectoryPath: String?
    public var recordingAutoCopyToClipboard: Bool

    // Annotation
    public var favoriteColors: [RGBAColor]
    public var selectedColorIndex: Int
    public var useRandomGradient: Bool
    public var defaultTool: DrawingTool
    public var strokeWidth: Double
    public var highlighterWidth: Double
    public var highlighterOpacity: Double
    public var shapeFillOpacity: Double
    public var textFontSize: Double
    public var autoEraseEnabled: Bool
    public var autoEraseDelaySeconds: Double
    public var passThroughModifier: PassThroughModifier

    // Cursor Highlight
    public var cursorShape: CursorHighlightShape
    public var cursorColor: RGBAColor
    public var cursorBorderColor: RGBAColor
    public var cursorSize: Double
    public var cursorOpacity: Double
    public var cursorBorderWidth: Double
    public var cursorTriggerMode: CursorTriggerMode
    public var cursorClickAnimationEnabled: Bool
    public var cursorIdleFadeDelay: Double

    // Spotlight
    public var spotlightShape: SpotlightShape
    public var spotlightRadius: Double
    public var spotlightDimOpacity: Double
    public var spotlightFeather: Double

    // Zoom / Magnifier
    public var zoomLevel: Double
    public var zoomLensSize: Double
    public var zoomShape: MagnifierShape
    public var zoomShowCrosshair: Bool

    // Whiteboard
    public var whiteboardTheme: WhiteboardTheme
    public var whiteboardCustomColor: RGBAColor
    public var whiteboardOpacity: Double
    public var whiteboardPattern: WhiteboardPattern

    // Quick Beautify export
    public var beautifyPadding: Double
    public var beautifyCornerRadius: Double
    public var beautifyShadowOpacity: Double

    // Shortcuts
    public var shortcuts: [GlobalHotKeyAction: KeyCombo]

    private enum LegacyKeys: String, CodingKey {
        case languageStorage
        case autoFinishAnnotationAfterRegionCaptureStorage
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case language
        case launchAtLogin
        case showFloatingToolbarByDefault
        case clearAnnotationsOnExit
        case autoFinishAnnotationAfterRegionCapture
        case autoSaveSessionScreenshots
        case screenshotDirectoryPath
        case clotheslineCollapsed
        case recordingCaptureSystemAudio
        case recordingCaptureMicrophone
        case recordingShowCursor
        case recordingFPS
        case recordingDirectoryPath
        case recordingAutoCopyToClipboard
        case favoriteColors
        case selectedColorIndex
        case useRandomGradient
        case defaultTool
        case strokeWidth
        case highlighterWidth
        case highlighterOpacity
        case shapeFillOpacity
        case textFontSize
        case autoEraseEnabled
        case autoEraseDelaySeconds
        case passThroughModifier
        case cursorShape
        case cursorColor
        case cursorBorderColor
        case cursorSize
        case cursorOpacity
        case cursorBorderWidth
        case cursorTriggerMode
        case cursorClickAnimationEnabled
        case cursorIdleFadeDelay
        case spotlightShape
        case spotlightRadius
        case spotlightDimOpacity
        case spotlightFeather
        case zoomLevel
        case zoomLensSize
        case zoomShape
        case zoomShowCrosshair
        case whiteboardTheme
        case whiteboardCustomColor
        case whiteboardOpacity
        case whiteboardPattern
        case beautifyPadding
        case beautifyCornerRadius
        case beautifyShadowOpacity
        case shortcuts
    }

    public init(
        language: AppLanguage = .system,
        launchAtLogin: Bool = false,
        showFloatingToolbarByDefault: Bool = true,
        clearAnnotationsOnExit: Bool = false,
        autoFinishAnnotationAfterRegionCapture: Bool = false,
        autoSaveSessionScreenshots: Bool = false,
        screenshotDirectoryPath: String = "~/Desktop/ScreenMark",
        clotheslineCollapsed: Bool = false,
        recordingCaptureSystemAudio: Bool = true,
        recordingCaptureMicrophone: Bool = false,
        recordingShowCursor: Bool = true,
        recordingFPS: Int = 30,
        recordingDirectoryPath: String? = nil,
        recordingAutoCopyToClipboard: Bool = true,
        favoriteColors: [RGBAColor] = RGBAColor.defaultFavoriteColors,
        selectedColorIndex: Int = 0,
        useRandomGradient: Bool = false,
        defaultTool: DrawingTool = .freehand,
        strokeWidth: Double = 5.0,
        highlighterWidth: Double = 22.0,
        highlighterOpacity: Double = 0.38,
        shapeFillOpacity: Double = 0.22,
        textFontSize: Double = 28.0,
        autoEraseEnabled: Bool = false,
        autoEraseDelaySeconds: Double = 3.0,
        passThroughModifier: PassThroughModifier = .fnKey,
        cursorShape: CursorHighlightShape = .circle,
        cursorColor: RGBAColor = RGBAColor(hex: 0xFFCC00, alpha: 0.45),
        cursorBorderColor: RGBAColor = RGBAColor(hex: 0xFF9500, alpha: 0.9),
        cursorSize: Double = 56.0,
        cursorOpacity: Double = 0.55,
        cursorBorderWidth: Double = 2.5,
        cursorTriggerMode: CursorTriggerMode = .always,
        cursorClickAnimationEnabled: Bool = true,
        cursorIdleFadeDelay: Double = 1.2,
        spotlightShape: SpotlightShape = .circle,
        spotlightRadius: Double = 140.0,
        spotlightDimOpacity: Double = 0.68,
        spotlightFeather: Double = 24.0,
        zoomLevel: Double = 2.2,
        zoomLensSize: Double = 240.0,
        zoomShape: MagnifierShape = .circle,
        zoomShowCrosshair: Bool = false,
        whiteboardTheme: WhiteboardTheme = .white,
        whiteboardCustomColor: RGBAColor = RGBAColor(hex: 0xF5F7FA),
        whiteboardOpacity: Double = 0.98,
        whiteboardPattern: WhiteboardPattern = .dots,
        beautifyPadding: Double = 48.0,
        beautifyCornerRadius: Double = 16.0,
        beautifyShadowOpacity: Double = 0.32,
        shortcuts: [GlobalHotKeyAction: KeyCombo] = AppSettings.defaultShortcuts
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.language = language
        self.launchAtLogin = launchAtLogin
        self.showFloatingToolbarByDefault = showFloatingToolbarByDefault
        self.clearAnnotationsOnExit = clearAnnotationsOnExit
        self.autoFinishAnnotationAfterRegionCapture = autoFinishAnnotationAfterRegionCapture
        self.autoSaveSessionScreenshots = autoSaveSessionScreenshots
        self.screenshotDirectoryPath = screenshotDirectoryPath
        self.clotheslineCollapsed = clotheslineCollapsed
        self.recordingCaptureSystemAudio = recordingCaptureSystemAudio
        self.recordingCaptureMicrophone = recordingCaptureMicrophone
        self.recordingShowCursor = recordingShowCursor
        self.recordingFPS = min(max(recordingFPS, 15), 60)
        self.recordingDirectoryPath = recordingDirectoryPath
        self.recordingAutoCopyToClipboard = recordingAutoCopyToClipboard
        self.favoriteColors = favoriteColors.isEmpty ? RGBAColor.defaultFavoriteColors : favoriteColors
        self.selectedColorIndex = min(max(selectedColorIndex, 0), max(0, self.favoriteColors.count - 1))
        self.useRandomGradient = useRandomGradient
        self.defaultTool = defaultTool
        self.strokeWidth = strokeWidth
        self.highlighterWidth = highlighterWidth
        self.highlighterOpacity = highlighterOpacity
        self.shapeFillOpacity = shapeFillOpacity
        self.textFontSize = textFontSize
        self.autoEraseEnabled = autoEraseEnabled
        self.autoEraseDelaySeconds = autoEraseDelaySeconds
        self.passThroughModifier = passThroughModifier
        self.cursorShape = cursorShape
        self.cursorColor = cursorColor
        self.cursorBorderColor = cursorBorderColor
        self.cursorSize = cursorSize
        self.cursorOpacity = cursorOpacity
        self.cursorBorderWidth = cursorBorderWidth
        self.cursorTriggerMode = cursorTriggerMode
        self.cursorClickAnimationEnabled = cursorClickAnimationEnabled
        self.cursorIdleFadeDelay = cursorIdleFadeDelay
        self.spotlightShape = spotlightShape
        self.spotlightRadius = spotlightRadius
        self.spotlightDimOpacity = spotlightDimOpacity
        self.spotlightFeather = spotlightFeather
        self.zoomLevel = zoomLevel
        self.zoomLensSize = zoomLensSize
        self.zoomShape = zoomShape
        self.zoomShowCrosshair = zoomShowCrosshair
        self.whiteboardTheme = whiteboardTheme
        self.whiteboardCustomColor = whiteboardCustomColor
        self.whiteboardOpacity = whiteboardOpacity
        self.whiteboardPattern = whiteboardPattern
        self.beautifyPadding = beautifyPadding
        self.beautifyCornerRadius = beautifyCornerRadius
        self.beautifyShadowOpacity = beautifyShadowOpacity
        self.shortcuts = shortcuts
    }

    public var recordingAudioConfig: RecordingAudioConfig {
        RecordingAudioConfig(
            captureSystemAudio: recordingCaptureSystemAudio,
            captureMicrophone: recordingCaptureMicrophone,
            showCursor: recordingShowCursor,
            framesPerSecond: recordingFPS
        )
    }

    public var effectiveRecordingDirectoryPath: String {
        recordingDirectoryPath ?? screenshotDirectoryPath
    }

    public var beautifySettings: BeautifySettings {
        BeautifySettings(
            padding: beautifyPadding,
            cornerRadius: beautifyCornerRadius,
            shadowOpacity: beautifyShadowOpacity
        )
    }

    /// Fault-tolerant decoder that migrates v1.0.0 keys (`languageStorage`,
    /// `autoFinishAnnotationAfterRegionCaptureStorage`) and preserves all valid settings
    /// even if an individual field is missing or corrupt.
    public init(from decoder: Decoder) throws {
        let defaults = AppSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)

        func decodeLossy<T: Decodable>(_ type: T.Type, forKey key: CodingKeys, default fallback: T) -> T {
            (try? container.decodeIfPresent(type, forKey: key)) ?? fallback
        }

        let decodedVersion = (try? container.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        self.schemaVersion = max(decodedVersion, Self.currentSchemaVersion)

        let modernLanguage = try? container.decodeIfPresent(AppLanguage.self, forKey: .language)
        let legacyLanguage = try? legacy.decodeIfPresent(AppLanguage.self, forKey: .languageStorage)
        self.language = modernLanguage ?? legacyLanguage ?? defaults.language

        self.launchAtLogin = decodeLossy(Bool.self, forKey: .launchAtLogin, default: defaults.launchAtLogin)
        self.showFloatingToolbarByDefault = decodeLossy(Bool.self, forKey: .showFloatingToolbarByDefault, default: defaults.showFloatingToolbarByDefault)
        self.clearAnnotationsOnExit = decodeLossy(Bool.self, forKey: .clearAnnotationsOnExit, default: defaults.clearAnnotationsOnExit)

        let modernAutoFinish = try? container.decodeIfPresent(Bool.self, forKey: .autoFinishAnnotationAfterRegionCapture)
        let legacyAutoFinish = try? legacy.decodeIfPresent(Bool.self, forKey: .autoFinishAnnotationAfterRegionCaptureStorage)
        self.autoFinishAnnotationAfterRegionCapture = modernAutoFinish ?? legacyAutoFinish ?? defaults.autoFinishAnnotationAfterRegionCapture

        self.autoSaveSessionScreenshots = decodeLossy(Bool.self, forKey: .autoSaveSessionScreenshots, default: defaults.autoSaveSessionScreenshots)
        self.screenshotDirectoryPath = decodeLossy(String.self, forKey: .screenshotDirectoryPath, default: defaults.screenshotDirectoryPath)
        self.clotheslineCollapsed = (try? container.decodeIfPresent(Bool.self, forKey: .clotheslineCollapsed)) ?? false

        self.recordingCaptureSystemAudio = decodeLossy(Bool.self, forKey: .recordingCaptureSystemAudio, default: defaults.recordingCaptureSystemAudio)
        self.recordingCaptureMicrophone = decodeLossy(Bool.self, forKey: .recordingCaptureMicrophone, default: defaults.recordingCaptureMicrophone)
        self.recordingShowCursor = decodeLossy(Bool.self, forKey: .recordingShowCursor, default: defaults.recordingShowCursor)
        let rawFPS = decodeLossy(Int.self, forKey: .recordingFPS, default: defaults.recordingFPS)
        self.recordingFPS = min(max(rawFPS, 15), 60)
        self.recordingDirectoryPath = try? container.decodeIfPresent(String.self, forKey: .recordingDirectoryPath)
        self.recordingAutoCopyToClipboard =
            (try? container.decodeIfPresent(Bool.self, forKey: .recordingAutoCopyToClipboard)) ?? true

        let decodedColors = decodeLossy([RGBAColor].self, forKey: .favoriteColors, default: defaults.favoriteColors)
        self.favoriteColors = decodedColors.isEmpty ? RGBAColor.defaultFavoriteColors : decodedColors
        let rawColorIndex = decodeLossy(Int.self, forKey: .selectedColorIndex, default: defaults.selectedColorIndex)
        self.selectedColorIndex = min(max(rawColorIndex, 0), max(0, self.favoriteColors.count - 1))

        self.useRandomGradient = decodeLossy(Bool.self, forKey: .useRandomGradient, default: defaults.useRandomGradient)
        self.defaultTool = decodeLossy(DrawingTool.self, forKey: .defaultTool, default: defaults.defaultTool)
        self.strokeWidth = decodeLossy(Double.self, forKey: .strokeWidth, default: defaults.strokeWidth)
        self.highlighterWidth = decodeLossy(Double.self, forKey: .highlighterWidth, default: defaults.highlighterWidth)
        self.highlighterOpacity = decodeLossy(Double.self, forKey: .highlighterOpacity, default: defaults.highlighterOpacity)
        self.shapeFillOpacity = decodeLossy(Double.self, forKey: .shapeFillOpacity, default: defaults.shapeFillOpacity)
        self.textFontSize = decodeLossy(Double.self, forKey: .textFontSize, default: defaults.textFontSize)
        self.autoEraseEnabled = decodeLossy(Bool.self, forKey: .autoEraseEnabled, default: defaults.autoEraseEnabled)
        self.autoEraseDelaySeconds = decodeLossy(Double.self, forKey: .autoEraseDelaySeconds, default: defaults.autoEraseDelaySeconds)
        self.passThroughModifier = decodeLossy(PassThroughModifier.self, forKey: .passThroughModifier, default: defaults.passThroughModifier)

        self.cursorShape = decodeLossy(CursorHighlightShape.self, forKey: .cursorShape, default: defaults.cursorShape)
        self.cursorColor = decodeLossy(RGBAColor.self, forKey: .cursorColor, default: defaults.cursorColor)
        self.cursorBorderColor = decodeLossy(RGBAColor.self, forKey: .cursorBorderColor, default: defaults.cursorBorderColor)
        self.cursorSize = decodeLossy(Double.self, forKey: .cursorSize, default: defaults.cursorSize)
        self.cursorOpacity = decodeLossy(Double.self, forKey: .cursorOpacity, default: defaults.cursorOpacity)
        self.cursorBorderWidth = decodeLossy(Double.self, forKey: .cursorBorderWidth, default: defaults.cursorBorderWidth)
        self.cursorTriggerMode = decodeLossy(CursorTriggerMode.self, forKey: .cursorTriggerMode, default: defaults.cursorTriggerMode)
        self.cursorClickAnimationEnabled = decodeLossy(Bool.self, forKey: .cursorClickAnimationEnabled, default: defaults.cursorClickAnimationEnabled)
        self.cursorIdleFadeDelay = decodeLossy(Double.self, forKey: .cursorIdleFadeDelay, default: defaults.cursorIdleFadeDelay)

        self.spotlightShape = decodeLossy(SpotlightShape.self, forKey: .spotlightShape, default: defaults.spotlightShape)
        self.spotlightRadius = decodeLossy(Double.self, forKey: .spotlightRadius, default: defaults.spotlightRadius)
        self.spotlightDimOpacity = decodeLossy(Double.self, forKey: .spotlightDimOpacity, default: defaults.spotlightDimOpacity)
        self.spotlightFeather = decodeLossy(Double.self, forKey: .spotlightFeather, default: defaults.spotlightFeather)

        self.zoomLevel = decodeLossy(Double.self, forKey: .zoomLevel, default: defaults.zoomLevel)
        self.zoomLensSize = decodeLossy(Double.self, forKey: .zoomLensSize, default: defaults.zoomLensSize)
        self.zoomShape = decodeLossy(MagnifierShape.self, forKey: .zoomShape, default: defaults.zoomShape)
        self.zoomShowCrosshair = decodeLossy(Bool.self, forKey: .zoomShowCrosshair, default: defaults.zoomShowCrosshair)

        self.whiteboardTheme = decodeLossy(WhiteboardTheme.self, forKey: .whiteboardTheme, default: defaults.whiteboardTheme)
        self.whiteboardCustomColor = decodeLossy(RGBAColor.self, forKey: .whiteboardCustomColor, default: defaults.whiteboardCustomColor)
        self.whiteboardOpacity = decodeLossy(Double.self, forKey: .whiteboardOpacity, default: defaults.whiteboardOpacity)
        self.whiteboardPattern = decodeLossy(WhiteboardPattern.self, forKey: .whiteboardPattern, default: defaults.whiteboardPattern)
        self.beautifyPadding = decodeLossy(Double.self, forKey: .beautifyPadding, default: defaults.beautifyPadding)
        self.beautifyCornerRadius = decodeLossy(Double.self, forKey: .beautifyCornerRadius, default: defaults.beautifyCornerRadius)
        self.beautifyShadowOpacity = decodeLossy(Double.self, forKey: .beautifyShadowOpacity, default: defaults.beautifyShadowOpacity)

        var mergedShortcuts = defaults.shortcuts
        // Codable stores enum-keyed dictionaries as alternating keys/values. Consume both
        // entries before decoding so an unknown action or broken combo only loses that pair.
        if var pairs = try? container.nestedUnkeyedContainer(forKey: .shortcuts) {
            while !pairs.isAtEnd,
                  let key = try? pairs.superDecoder(), !pairs.isAtEnd,
                  let value = try? pairs.superDecoder() {
                guard let action = try? GlobalHotKeyAction(from: key),
                      let combo = try? KeyCombo(from: value) else { continue }
                mergedShortcuts[action] = combo
            }
        }
        self.shortcuts = mergedShortcuts
    }

    public static var defaultShortcuts: [GlobalHotKeyAction: KeyCombo] {
        var dict: [GlobalHotKeyAction: KeyCombo] = [:]
        for action in GlobalHotKeyAction.allCases {
            dict[action] = action.defaultCombo
        }
        return dict
    }

    public var activeSolidColor: RGBAColor {
        guard !favoriteColors.isEmpty else { return .presentifyRed }
        let idx = min(max(selectedColorIndex, 0), favoriteColors.count - 1)
        return favoriteColors[idx]
    }

    public func shortcut(for action: GlobalHotKeyAction) -> KeyCombo {
        shortcuts[action] ?? action.defaultCombo
    }

    /// Returns another global action that already uses `combo`, if any.
    public func conflictingAction(
        for combo: KeyCombo,
        excluding action: GlobalHotKeyAction
    ) -> GlobalHotKeyAction? {
        for candidate in GlobalHotKeyAction.allCases where candidate != action {
            if shortcut(for: candidate) == combo {
                return candidate
            }
        }
        return nil
    }

    /// Adjusts stroke width, highlighter width, and linked text font size together so toolbar `-`/`+`,
    /// `[`/`]`, and `⌃-`/`⌃=` control thickness consistently across every drawing tool.
    public mutating func adjustStrokeAndTextSize(stepDelta: Double) {
        let dir: Double = stepDelta >= 0 ? 1.0 : -1.0
        let steps = max(1.0, abs(stepDelta))
        strokeWidth = min(max(strokeWidth + dir * steps, 1.5), 28.0)
        highlighterWidth = min(max(highlighterWidth + dir * steps * 3.0, 8.0), 64.0)
        textFontSize = min(max(textFontSize + dir * steps * 3.0, 14.0), 72.0)
    }

    public static let userDefaultsKey = "com.screenmark.app.settings.v1"

    public static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: userDefaultsKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.userDefaultsKey)
        }
    }
}
