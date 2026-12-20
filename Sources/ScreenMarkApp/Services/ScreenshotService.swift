import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenMarkCore

public struct ScreenshotResult: @unchecked Sendable {
    public let cgImage: CGImage
    public let pngData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let copiedToClipboard: Bool
    public let savedURL: URL?
}

public enum ScreenshotError: LocalizedError {
    case screenRecordingPermissionRequired
    case captureFailed(String)
    case cropOutOfBounds
    case encodeFailed

    public var errorDescription: String? {
        switch self {
        case .screenRecordingPermissionRequired:
            return L10n.string("error.screenshot.permission_required")
        case .captureFailed(let detail):
            return L10n.format("error.screenshot.capture_failed", detail)
        case .cropOutOfBounds:
            return L10n.string("error.screenshot.crop_out_of_bounds")
        case .encodeFailed:
            return L10n.string("error.screenshot.encode_failed")
        }
    }
}

@MainActor
public final class ScreenshotService {
    public static let shared = ScreenshotService()
    private init() {}

    /// Full-screen or region screenshot: composites underlying desktop (including any existing pinned screenshots!)
    /// + live annotations, copies PNG+TIFF directly to macOS Clipboard, and optionally saves PNG to disk.
    public func capture(
        screen: NSScreen,
        cropRectInView: Rect2D?,
        document: AnnotationDocument,
        isWhiteboard: Bool,
        settings: AppSettings,
        excludedWindowNumbers: Set<Int> = [],
        copyToClipboard: Bool = true,
        saveToDisk: Bool = false,
        completion: (@MainActor (Result<ScreenshotResult, Error>) -> Void)? = nil
    ) {
        let screenSize = screen.frame.size
        let scale = screen.backingScaleFactor
        let items = document.items(forDisplay: screen.displayID)
        let now = Date().timeIntervalSinceReferenceDate

        Task { @MainActor in
            var backgroundImage: CGImage? = nil
            if !isWhiteboard {
                do {
                    backgroundImage = try await captureDisplayBackground(for: screen, excludedWindowNumbers: excludedWindowNumbers)
                } catch {
                    let nsErr = error as NSError
                    // ScreenCaptureKit error -3801 (user declined TCC) or permission denial
                    if nsErr.domain == SCStreamErrorDomain && nsErr.code == -3801 {
                        _ = PermissionsService.shared.requestScreenRecordingPermission()
                        completion?(.failure(ScreenshotError.screenRecordingPermissionRequired))
                    } else if !PermissionsService.shared.hasScreenRecordingPermission {
                        _ = PermissionsService.shared.requestScreenRecordingPermission()
                        completion?(.failure(ScreenshotError.screenRecordingPermissionRequired))
                    } else {
                        completion?(.failure(ScreenshotError.captureFailed(error.localizedDescription)))
                    }
                    return
                }
            }

            guard var fullImage = renderCompositeImage(
                size: screenSize,
                scale: scale,
                backgroundImage: backgroundImage,
                isWhiteboard: isWhiteboard,
                items: items,
                settings: settings,
                now: now
            ) else {
                completion?(.failure(ScreenshotError.encodeFailed))
                return
            }

            if let cropRect = cropRectInView {
                let pixelRect = GeometryEngine.pixelCropRect(
                    forAppKitRect: cropRect,
                    inScreenSize: screenSize,
                    scale: Double(scale)
                )
                guard pixelRect.width >= 2, pixelRect.height >= 2,
                      let cropped = fullImage.cropping(to: pixelRect) else {
                    completion?(.failure(ScreenshotError.cropOutOfBounds))
                    return
                }
                fullImage = cropped
            }

            let bitmap = NSBitmapImageRep(cgImage: fullImage)
            guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
                completion?(.failure(ScreenshotError.encodeFailed))
                return
            }

            if copyToClipboard {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                let pbItem = NSPasteboardItem()
                pbItem.setData(pngData, forType: .png)
                if let tiffData = bitmap.tiffRepresentation {
                    pbItem.setData(tiffData, forType: .tiff)
                }
                pasteboard.writeObjects([pbItem])
                playShutterSound()
            }

            var savedURL: URL? = nil
            if saveToDisk {
                do {
                    let dirPath = (settings.screenshotDirectoryPath as NSString).expandingTildeInPath
                    let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
                    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                    let kind = isWhiteboard ? "Whiteboard" : (cropRectInView == nil ? "FullScreen" : "Region")
                    let fileURL = dirURL.appendingPathComponent("ScreenMark_\(kind)_\(formatter.string(from: Date())).png")
                    try pngData.write(to: fileURL)
                    savedURL = fileURL
                } catch {
                    completion?(.failure(error))
                    return
                }
            }

            completion?(.success(ScreenshotResult(
                cgImage: fullImage,
                pngData: pngData,
                pixelWidth: fullImage.width,
                pixelHeight: fullImage.height,
                copiedToClipboard: copyToClipboard,
                savedURL: savedURL
            )))
        }
    }

    private func playShutterSound() {
        let captureSoundPath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if FileManager.default.fileExists(atPath: captureSoundPath),
           let sound = NSSound(contentsOfFile: captureSoundPath, byReference: true) {
            sound.play()
        } else {
            NSSound(named: NSSound.Name("Pop"))?.play()
        }
    }

    private func captureDisplayBackground(for screen: NSScreen, excludedWindowNumbers: Set<Int>) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let displayID = screen.displayID
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw ScreenshotError.captureFailed(L10n.string("error.screenshot.no_display"))
        }
        let filter: SCContentFilter
        if excludedWindowNumbers.isEmpty {
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let excludedApps = content.applications.filter { $0.processID == ownPID }
            filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
        } else {
            // Exclude only ScreenMark overlays/toolbars so existing PinnedScreenshotPanels remain visible!
            let excludedWindows = content.windows.filter { excludedWindowNumbers.contains(Int($0.windowID)) }
            filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        }
        let config = SCStreamConfiguration()
        config.width = Int(round(screen.frame.width * screen.backingScaleFactor))
        config.height = Int(round(screen.frame.height * screen.backingScaleFactor))
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private func renderCompositeImage(
        size: CGSize,
        scale: CGFloat,
        backgroundImage: CGImage?,
        isWhiteboard: Bool,
        items: [AnnotationItem],
        settings: AppSettings,
        now: TimeInterval
    ) -> CGImage? {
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
            now: now,
            mosaicSourceImage: backgroundImage,
            canvasBounds: bounds
        )

        return ctx.makeImage()
    }

    /// Captures a frozen display snapshot (compositing any live desktop annotations if provided)
    /// for interactive region capture (live pixel mosaic + instant OCR/copy/pin/save) and live desktop mosaic.
    public func captureDisplaySnapshot(
        for screen: NSScreen,
        document: AnnotationDocument? = nil,
        isWhiteboard: Bool = false,
        settings: AppSettings? = nil,
        excludedWindowNumbers: Set<Int> = []
    ) async throws -> CGImage {
        let screenSize = screen.frame.size
        let scale = screen.backingScaleFactor
        var bg: CGImage? = nil
        if !isWhiteboard {
            do {
                bg = try await captureDisplayBackground(for: screen, excludedWindowNumbers: excludedWindowNumbers)
            } catch {
                let nsErr = error as NSError
                if (nsErr.domain == SCStreamErrorDomain && nsErr.code == -3801) || !PermissionsService.shared.hasScreenRecordingPermission {
                    _ = PermissionsService.shared.requestScreenRecordingPermission()
                    throw ScreenshotError.screenRecordingPermissionRequired
                }
                throw ScreenshotError.captureFailed(error.localizedDescription)
            }
        }
        guard let document, let settings else {
            if let bg { return bg }
            throw ScreenshotError.captureFailed(L10n.string("error.screenshot.screen_unavailable"))
        }
        let items = document.items(forDisplay: screen.displayID)
        let now = Date().timeIntervalSinceReferenceDate
        guard let composite = renderCompositeImage(
            size: screenSize,
            scale: scale,
            backgroundImage: bg,
            isWhiteboard: isWhiteboard,
            items: items,
            settings: settings,
            now: now
        ) else {
            throw ScreenshotError.encodeFailed
        }
        return composite
    }

    /// Composites region-capture annotations (including real pixel mosaic) onto a frozen display snapshot,
    /// crops to `cropRectInView`, optionally copies to clipboard and/or writes to `saveURL`.
    public func composeFromSnapshot(
        snapshotImage: CGImage,
        screenSize: CGSize,
        scale: CGFloat,
        cropRectInView: Rect2D,
        items: [AnnotationItem],
        settings: AppSettings,
        copyToClipboard: Bool,
        saveToDisk: Bool = false,
        explicitSaveURL: URL? = nil
    ) throws -> ScreenshotResult {
        let now = Date().timeIntervalSinceReferenceDate
        guard let fullImage = renderCompositeImage(
            size: screenSize,
            scale: scale,
            backgroundImage: snapshotImage,
            isWhiteboard: false,
            items: items,
            settings: settings,
            now: now
        ) else {
            throw ScreenshotError.encodeFailed
        }

        let pixelRect = GeometryEngine.pixelCropRect(
            forAppKitRect: cropRectInView,
            inScreenSize: screenSize,
            scale: Double(scale)
        )
        guard pixelRect.width >= 2, pixelRect.height >= 2,
              let cropped = fullImage.cropping(to: pixelRect) else {
            throw ScreenshotError.cropOutOfBounds
        }

        let bitmap = NSBitmapImageRep(cgImage: cropped)
        guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw ScreenshotError.encodeFailed
        }

        if copyToClipboard {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let pbItem = NSPasteboardItem()
            pbItem.setData(pngData, forType: .png)
            if let tiffData = bitmap.tiffRepresentation {
                pbItem.setData(tiffData, forType: .tiff)
            }
            pasteboard.writeObjects([pbItem])
            playShutterSound()
        }

        var savedURL: URL? = nil
        if let explicitSaveURL {
            try pngData.write(to: explicitSaveURL)
            savedURL = explicitSaveURL
        } else if saveToDisk {
            let dirPath = (settings.screenshotDirectoryPath as NSString).expandingTildeInPath
            let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let fileURL = dirURL.appendingPathComponent("ScreenMark_Region_\(formatter.string(from: Date())).png")
            try pngData.write(to: fileURL)
            savedURL = fileURL
        }

        return ScreenshotResult(
            cgImage: cropped,
            pngData: pngData,
            pixelWidth: cropped.width,
            pixelHeight: cropped.height,
            copiedToClipboard: copyToClipboard,
            savedURL: savedURL
        )
    }
}
