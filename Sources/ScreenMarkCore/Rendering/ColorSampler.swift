import CoreGraphics
import Foundation

public struct SampledColor: Equatable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var rgbString: String { "RGB(\(red), \(green), \(blue))" }

    public var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }
}

/// Samples a single pixel from a frozen snapshot in AppKit view coordinates (bottom-left origin).
public enum ColorSampler {
    public static func sample(
        from image: CGImage,
        atViewPoint point: Point2D,
        viewSize: CGSize,
        backingScale: Double = 2.0
    ) -> SampledColor? {
        let crop = GeometryEngine.pixelCropRect(
            forAppKitRect: Rect2D(x: point.x, y: point.y, width: 1, height: 1),
            inScreenSize: viewSize,
            scale: backingScale
        )
        let px = Int(crop.origin.x)
        let py = Int(crop.origin.y)
        guard px >= 0, py >= 0, px < image.width, py < image.height else { return nil }

        guard let data = image.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return nil }
        let bpp = image.bitsPerPixel / 8
        let bytesPerRow = image.bytesPerRow
        let offset = py * bytesPerRow + px * bpp
        guard offset + 2 < CFDataGetLength(data) else { return nil }

        switch bpp {
        case 4:
            return SampledColor(red: ptr[offset], green: ptr[offset + 1], blue: ptr[offset + 2], alpha: ptr[offset + 3])
        case 3:
            return SampledColor(red: ptr[offset], green: ptr[offset + 1], blue: ptr[offset + 2])
        default:
            return nil
        }
    }
}