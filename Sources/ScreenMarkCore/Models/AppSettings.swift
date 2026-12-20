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
    // General
    private var languageStorage: AppLanguage?
    public var launchAtLogin: Bool
    public var showFloatingToolbarByDefault: Bool
    public var clearAnnotationsOnExit: Bool
    private var autoFinishAnnotationAfterRegionCaptureStorage: Bool?
    public var autoSaveSessionScreenshots: Bool
    public var screenshotDirectoryPath: String

    public var language: AppLanguage {
        get { languageStorage ?? .system }
        set { languageStorage = newValue }
    }

    public var autoFinishAnnotationAfterRegionCapture: Bool {
        get { autoFinishAnnotationAfterRegionCaptureStorage ?? false }
        set { autoFinishAnnotationAfterRegionCaptureStorage = newValue }
    }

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

    // Shortcuts
    public var shortcuts: [GlobalHotKeyAction: KeyCombo]

    public init(
        language: AppLanguage = .system,
        launchAtLogin: Bool = false,
        showFloatingToolbarByDefault: Bool = true,
        clearAnnotationsOnExit: Bool = false,
        autoFinishAnnotationAfterRegionCapture: Bool = false,
        autoSaveSessionScreenshots: Bool = false,
        screenshotDirectoryPath: String = "~/Desktop/ScreenMark",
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
        shortcuts: [GlobalHotKeyAction: KeyCombo] = AppSettings.defaultShortcuts
    ) {
        self.languageStorage = language
        self.launchAtLogin = launchAtLogin
        self.showFloatingToolbarByDefault = showFloatingToolbarByDefault
        self.clearAnnotationsOnExit = clearAnnotationsOnExit
        self.autoFinishAnnotationAfterRegionCaptureStorage = autoFinishAnnotationAfterRegionCapture
        self.autoSaveSessionScreenshots = autoSaveSessionScreenshots
        self.screenshotDirectoryPath = screenshotDirectoryPath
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
        self.shortcuts = shortcuts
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
