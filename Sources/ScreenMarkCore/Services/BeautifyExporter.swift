import CoreGraphics
import Foundation

public struct BeautifySettings: Equatable, Sendable {
    public var padding: Double
    public var cornerRadius: Double
    public var shadowOpacity: Double

    public init(padding: Double = 48.0, cornerRadius: Double = 16.0, shadowOpacity: Double = 0.32) {
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadowOpacity = shadowOpacity
    }
}

/// Computes layout for Quick Beautify export: rounded card + gradient wallpaper padding.
public enum BeautifyExporter {
    public static func outputDimensions(
        forContentSize content: CGSize,
        settings: BeautifySettings
    ) -> CGSize {
        let pad = CGFloat(max(0, settings.padding))
        return CGSize(
            width: content.width + pad * 2,
            height: content.height + pad * 2
        )
    }

    public static func contentRect(in outputSize: CGSize, settings: BeautifySettings) -> CGRect {
        let pad = CGFloat(max(0, settings.padding))
        return CGRect(
            x: pad,
            y: pad,
            width: outputSize.width - pad * 2,
            height: outputSize.height - pad * 2
        )
    }

    public static func roundedClipPath(for contentRect: CGRect, settings: BeautifySettings) -> CGPath {
        let radius = CGFloat(max(0, min(settings.cornerRadius, min(contentRect.width, contentRect.height) * 0.5)))
        return CGPath(roundedRect: contentRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// Draws a soft diagonal gradient backdrop suitable for social / doc exports.
    public static func drawGradientBackdrop(in ctx: CGContext, bounds: CGRect) {
        let cs = CGColorSpaceCreateDeviceRGB()
        let colors = [
            RGBAColor(hex: 0x667EEA).cgColor,
            RGBAColor(hex: 0x764BA2).cgColor,
            RGBAColor(hex: 0xF093FB).cgColor
        ] as CFArray
        guard let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.55, 1.0]) else { return }
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: bounds.minX, y: bounds.maxY),
            end: CGPoint(x: bounds.maxX, y: bounds.minY),
            options: []
        )
    }
}