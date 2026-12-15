import CoreGraphics
import Foundation

public struct RGBAColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0.0), 1.0)
        self.green = min(max(green, 0.0), 1.0)
        self.blue = min(max(blue, 0.0), 1.0)
        self.alpha = min(max(alpha, 0.0), 1.0)
    }

    public init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    public func withAlpha(_ newAlpha: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: newAlpha)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public var hexString: String {
        let r = Int(round(red * 255))
        let g = Int(round(green * 255))
        let b = Int(round(blue * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public static func interpolated(from start: RGBAColor, to end: RGBAColor, t: Double) -> RGBAColor {
        let clamped = min(max(t, 0.0), 1.0)
        return RGBAColor(
            red: start.red + (end.red - start.red) * clamped,
            green: start.green + (end.green - start.green) * clamped,
            blue: start.blue + (end.blue - start.blue) * clamped,
            alpha: start.alpha + (end.alpha - start.alpha) * clamped
        )
    }
}

public struct GradientPalette: Codable, Equatable, Hashable, Sendable {
    public var start: RGBAColor
    public var end: RGBAColor

    public init(start: RGBAColor, end: RGBAColor) {
        self.start = start
        self.end = end
    }

    public static let presets: [GradientPalette] = [
        GradientPalette(start: RGBAColor(hex: 0xFF3B6B), end: RGBAColor(hex: 0xFF9E2C)),
        GradientPalette(start: RGBAColor(hex: 0x00C6FF), end: RGBAColor(hex: 0x0072FF)),
        GradientPalette(start: RGBAColor(hex: 0x8E2DE2), end: RGBAColor(hex: 0xFF4E8C)),
        GradientPalette(start: RGBAColor(hex: 0x11998E), end: RGBAColor(hex: 0x38EF7D)),
        GradientPalette(start: RGBAColor(hex: 0xF7971E), end: RGBAColor(hex: 0xFFD200)),
        GradientPalette(start: RGBAColor(hex: 0xFC5C7D), end: RGBAColor(hex: 0x6A82FB)),
        GradientPalette(start: RGBAColor(hex: 0x00F2FE), end: RGBAColor(hex: 0x4FACFE)),
        GradientPalette(start: RGBAColor(hex: 0xF953C6), end: RGBAColor(hex: 0xB91D73))
    ]

    public static func random(excluding last: GradientPalette? = nil) -> GradientPalette {
        let candidates = presets.filter { $0 != last }
        return (candidates.isEmpty ? presets : candidates).randomElement() ?? presets[0]
    }
}

public enum StrokeColorStyle: Codable, Equatable, Hashable, Sendable {
    case solid(RGBAColor)
    case gradient(GradientPalette)

    public var primaryColor: RGBAColor {
        switch self {
        case .solid(let color): return color
        case .gradient(let gradient): return gradient.start
        }
    }
}

public extension RGBAColor {
    static let presentifyRed = RGBAColor(hex: 0xFF3B30)
    static let presentifyAmber = RGBAColor(hex: 0xFF9500)
    static let presentifyYellow = RGBAColor(hex: 0xFFCC00)
    static let presentifyGreen = RGBAColor(hex: 0x34C759)
    static let presentifyBlue = RGBAColor(hex: 0x0A84FF)
    static let presentifyPurple = RGBAColor(hex: 0xAF52DE)
    static let presentifyWhite = RGBAColor(hex: 0xFFFFFF)
    static let presentifyBlack = RGBAColor(hex: 0x14161A)
    static let presentifyWarmPaper = RGBAColor(hex: 0xFAF6EE)

    static let defaultFavoriteColors: [RGBAColor] = [
        .presentifyRed,
        .presentifyBlue,
        .presentifyGreen,
        .presentifyYellow,
        .presentifyPurple
    ]
}
