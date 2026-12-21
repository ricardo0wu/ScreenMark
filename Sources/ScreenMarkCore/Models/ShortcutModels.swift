import Foundation

public struct ModifierFlagsModel: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let control = ModifierFlagsModel(rawValue: 1 << 0)
    public static let option = ModifierFlagsModel(rawValue: 1 << 1)
    public static let shift = ModifierFlagsModel(rawValue: 1 << 2)
    public static let command = ModifierFlagsModel(rawValue: 1 << 3)

    public var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        if contains(.command) { result |= 0x0100 } // cmdKey
        if contains(.shift)   { result |= 0x0200 } // shiftKey
        if contains(.option)  { result |= 0x0800 } // optionKey
        if contains(.control) { result |= 0x1000 } // controlKey
        return result
    }

    public var displaySymbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option)  { s += "⌥" }
        if contains(.shift)   { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

public struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: ModifierFlagsModel

    public init(keyCode: UInt32, modifiers: ModifierFlagsModel) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var displayString: String {
        modifiers.displaySymbols + Self.keyName(for: keyCode)
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "↩"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "⇥"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "⌫"
        case 53: return "Esc"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 99: return "F3"
        case 100: return "F8"
        case 101: return "F9"
        case 103: return "F11"
        case 109: return "F10"
        case 111: return "F12"
        case 118: return "F4"
        case 120: return "F2"
        case 122: return "F1"
        default: return "Key(\(keyCode))"
        }
    }

    public static func isFunctionKeyCode(_ keyCode: UInt32) -> Bool {
        switch keyCode {
        case 96, 97, 98, 99, 100, 101, 103, 109, 111, 118, 120, 122:
            return true
        default:
            return false
        }
    }
}

public enum GlobalHotKeyAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case toggleAnnotate
    case toggleAnnotateWithoutControls
    case toggleCursorHighlight
    case toggleSpotlight
    case toggleZoom
    case toggleWhiteboard
    case toggleInteractivePassThrough
    case decreaseEffectSize
    case increaseEffectSize
    case captureFullScreen
    case captureRegion
    case recordRegion
    case restoreClosedPin

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .toggleAnnotate: return L10n.string("hotkey.toggle_annotate")
        case .toggleAnnotateWithoutControls: return L10n.string("hotkey.toggle_annotate_clean")
        case .toggleCursorHighlight: return L10n.string("hotkey.toggle_cursor_highlight")
        case .toggleSpotlight: return L10n.string("hotkey.toggle_spotlight")
        case .toggleZoom: return L10n.string("hotkey.toggle_zoom")
        case .toggleWhiteboard: return L10n.string("hotkey.toggle_whiteboard")
        case .toggleInteractivePassThrough: return L10n.string("hotkey.toggle_pass_through")
        case .decreaseEffectSize: return L10n.string("hotkey.decrease_effect_size")
        case .increaseEffectSize: return L10n.string("hotkey.increase_effect_size")
        case .captureFullScreen: return L10n.string("hotkey.capture_full_screen")
        case .captureRegion: return L10n.string("hotkey.capture_region")
        case .recordRegion: return L10n.string("hotkey.record_region")
        case .restoreClosedPin: return L10n.string("hotkey.restore_closed_pin")
        }
    }

    public var numericID: UInt32 {
        switch self {
        case .toggleAnnotate: return 101
        case .toggleAnnotateWithoutControls: return 102
        case .toggleCursorHighlight: return 103
        case .toggleSpotlight: return 104
        case .toggleZoom: return 105
        case .toggleWhiteboard: return 106
        case .toggleInteractivePassThrough: return 107
        case .decreaseEffectSize: return 108
        case .increaseEffectSize: return 109
        case .captureFullScreen: return 110
        case .captureRegion: return 111
        case .recordRegion: return 113
        case .restoreClosedPin: return 112
        }
    }

    public var defaultCombo: KeyCombo {
        switch self {
        case .toggleAnnotate:
            return KeyCombo(keyCode: 0, modifiers: [.control])                 // ⌃A
        case .toggleAnnotateWithoutControls:
            return KeyCombo(keyCode: 0, modifiers: [.control, .option])        // ⌃⌥A
        case .toggleCursorHighlight:
            return KeyCombo(keyCode: 1, modifiers: [.control])                 // ⌃S
        case .toggleSpotlight:
            return KeyCombo(keyCode: 37, modifiers: [.control])                // ⌃L
        case .toggleZoom:
            return KeyCombo(keyCode: 6, modifiers: [.control])                 // ⌃Z
        case .toggleWhiteboard:
            return KeyCombo(keyCode: 13, modifiers: [.control, .option])       // ⌃⌥W
        case .toggleInteractivePassThrough:
            return KeyCombo(keyCode: 34, modifiers: [.control, .option])       // ⌃⌥I
        case .decreaseEffectSize:
            return KeyCombo(keyCode: 27, modifiers: [.control])                // ⌃-
        case .increaseEffectSize:
            return KeyCombo(keyCode: 24, modifiers: [.control])                // ⌃=
        case .captureFullScreen:
            return KeyCombo(keyCode: 1, modifiers: [.control, .shift])         // ⌃⇧S
        case .captureRegion:
            return KeyCombo(keyCode: 7, modifiers: [.control, .shift])         // ⌃⇧X
        case .recordRegion:
            return KeyCombo(keyCode: 22, modifiers: [.shift, .command])        // ⇧⌘6
        case .restoreClosedPin:
            return KeyCombo(keyCode: 15, modifiers: [.control, .shift])        // ⌃⇧R
        }
    }
}
