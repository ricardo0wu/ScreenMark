import AppKit
import Foundation

/// Centralized z-order hierarchy for every ScreenMark overlay panel.
/// Eliminates ad-hoc `.screenSaver + N` magic offsets and resolves the prior `+3` collision
/// between `OCRResultPanel` and `RegionCapturePanel`.
public enum OverlayWindowLevel: Int, Comparable, CaseIterable, Sendable {
    case pinnedCard = 0
    case pinAnnotationToolbar = 1
    case annotationCanvas = 2
    case cursorEffects = 3
    case floatingToolbar = 4
    case shortcutsCheatsheet = 5
    case ocrResult = 6
    case regionCapture = 7
    case regionRecordingHUD = 8
    case recordingControls = 9
    case toast = 10

    public static func < (lhs: OverlayWindowLevel, rhs: OverlayWindowLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var windowLevel: NSWindow.Level {
        switch self {
        case .pinnedCard:
            return .floating
        case .pinAnnotationToolbar:
            return NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        case .annotationCanvas:
            return NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        case .cursorEffects:
            return .screenSaver
        case .floatingToolbar:
            return NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        case .shortcutsCheatsheet:
            return NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        case .ocrResult:
            return NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        case .regionCapture:
            return NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 4)
        case .regionRecordingHUD:
            return NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 5)
        case .recordingControls:
            return NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 6)
        case .toast:
            return NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 7)
        }
    }
}
