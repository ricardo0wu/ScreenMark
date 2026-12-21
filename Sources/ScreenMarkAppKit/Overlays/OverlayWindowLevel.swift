import AppKit
import Foundation

/// Centralized z-order hierarchy for every ScreenMark overlay panel.
/// Eliminates ad-hoc `.screenSaver + N` magic offsets and resolves the prior `+3` collision
/// between `OCRResultPanel` and `RegionCapturePanel`.
public enum OverlayWindowLevel: Int, Comparable, CaseIterable, Sendable {
    case pinnedCard = 0
    case annotationCanvas = 1
    case cursorEffects = 2
    case floatingToolbar = 3
    case shortcutsCheatsheet = 4
    case ocrResult = 5
    case regionCapture = 6
    case regionRecordingHUD = 7
    case recordingControls = 8
    case toast = 9

    public static func < (lhs: OverlayWindowLevel, rhs: OverlayWindowLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var windowLevel: NSWindow.Level {
        switch self {
        case .pinnedCard:
            return .floating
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
