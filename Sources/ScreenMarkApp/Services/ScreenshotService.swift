import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenMarkCore

@MainActor
public final class ScreenshotService {
    public static let shared = ScreenshotService()
    private init() {}

    public func saveAnnotatedScreenshot(
        screen: NSScreen,
        document: AnnotationDocument,
        isWhiteboard: Bool,
        settings: AppSettings,
        completion: (@MainActor (Result<URL, Error>) -> Void)? = nil
    ) {
        let dirPath = (settings.screenshotDirectoryPath as NSString).expandingTildeInPath
        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            completion?(.failure(error))
            return
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let prefix = isWhiteboard ? "ScreenMark_Whiteboard" : "ScreenMark_Annotation"
        let fileURL = dirURL.appendingPathComponent("\(prefix)_\(formatter.string(from: Date())).png")

        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        let scale = screen.backingScaleFactor
        let items = document.items(forDisplay: screen.displayID)
        let now = Date().timeIntervalSinceReferenceDate

        Task { @MainActor in
            var backgroundImage: CGImage? = nil
            if !isWhiteboard && PermissionsService.shared.hasScreenRecordingPermission {
                backgroundImage = await captureDisplayBackground(for: screen)
            }

            guard let pngData = renderCompositePNG(
                size: bounds.size,
                scale: scale,
                backgroundImage: backgroundImage,
                isWhiteboard: isWhiteboard,
                items: items,
                settings: settings,
                now: now
            ) else {
                let err = NSError(domain: "ScreenMark", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode screenshot PNG"])
                completion?(.failure(err))
                return
            }

            do {
                try pngData.write(to: fileURL)
                completion?(.success(fileURL))
            } catch {
                completion?(.failure(error))
            }
        }
    }

    private func captureDisplayBackground(for screen: NSScreen) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let displayID = screen.displayID
            guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
                return nil
            }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let excludedApps = content.applications.filter { $0.processID == ownPID }
            let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.width = Int(screen.frame.width * screen.backingScaleFactor)
            config.height = Int(screen.frame.height * screen.backingScaleFactor)
            config.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            return nil
        }
    }

    private func renderCompositePNG(
        size: CGSize,
        scale: CGFloat,
        backgroundImage: CGImage?,
        isWhiteboard: Bool,
        items: [AnnotationItem],
        settings: AppSettings,
        now: TimeInterval
    ) -> Data? {
        let pxW = max(1, Int(round(size.width * scale)))
        let pxH = max(1, Int(round(size.height * scale)))
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.scaleBy(x: scale, y: scale)
        let bounds = CGRect(origin: .zero, size: size)

        if isWhiteboard {
            CanvasRenderer.renderWhiteboard(in: ctx, bounds: bounds, settings: settings)
        } else if let bg = backgroundImage {
            ctx.draw(bg, in: bounds)
        } else {
            ctx.clear(bounds)
        }

        CanvasRenderer.renderAnnotations(
            in: ctx,
            items: items,
            draftItem: nil,
            selectionRect: nil,
            settings: settings,
            now: now
        )

        guard let cgImage = ctx.makeImage() else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        return bitmap.representation(using: .png, properties: [:])
    }
}
