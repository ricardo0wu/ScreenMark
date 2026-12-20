import CoreGraphics
import Foundation
import ImageIO
import ScreenMarkCore

@MainActor
public enum BeautifyRenderService {
    public static func renderPNG(from source: CGImage, settings: AppSettings) -> Data? {
        let beautify = settings.beautifySettings
        let contentSize = CGSize(width: source.width, height: source.height)
        let outputSize = BeautifyExporter.outputDimensions(forContentSize: contentSize, settings: beautify)
        let contentRect = BeautifyExporter.contentRect(in: outputSize, settings: beautify)

        guard let ctx = CGContext(
            data: nil,
            width: Int(outputSize.width),
            height: Int(outputSize.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        BeautifyExporter.drawGradientBackdrop(in: ctx, bounds: CGRect(origin: .zero, size: outputSize))

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -10),
            blur: 24,
            color: RGBAColor(red: 0, green: 0, blue: 0, alpha: beautify.shadowOpacity).cgColor
        )
        let clip = BeautifyExporter.roundedClipPath(for: contentRect, settings: beautify)
        ctx.addPath(clip)
        ctx.clip()
        ctx.draw(source, in: contentRect)
        ctx.restoreGState()

        guard let out = ctx.makeImage() else { return nil }
        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutable, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutable as Data
    }
}