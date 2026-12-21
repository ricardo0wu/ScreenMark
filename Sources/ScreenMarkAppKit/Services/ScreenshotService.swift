import AppKit
import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import ScreenMarkCore
import UniformTypeIdentifiers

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

private struct SendableCGImage: @unchecked Sendable {
    let image: CGImage
}

private struct SendableShareableContent: @unchecked Sendable {
    let content: SCShareableContent
}

/// Lazily encodes uncompressed TIFF only if a pasting application explicitly requests `.tiff`.
/// PNG data is written eagerly on the same `NSPasteboardItem` so standard pasting is instant and survives app exit.
private final class LazyTIFFPasteboardProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let cgImage: CGImage

    init(cgImage: CGImage) {
        self.cgImage = cgImage
        super.init()
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff else { return }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else {
            return
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        if CGImageDestinationFinalize(dest) {
            item.setData(data as Data, forType: .tiff)
        }
    }
}

private struct DisplayCaptureDescriptor: Sendable {
    let displayID: CGDirectDisplayID
    let size: CGSize
    let scale: CGFloat
    let items: [AnnotationItem]
}

@MainActor
public final class LivePasteboardWriter: PasteboardWriting {
    private var activePasteboardProvider: LazyTIFFPasteboardProvider?

    public init() {}

    public func writeString(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Writes PNG eagerly and registers a lazy `NSPasteboardItemDataProvider` for TIFF so copying large
    /// Retina screenshots never synchronously allocates/encodes huge uncompressed TIFF buffers unless requested.
    public func writeImage(pngData: Data, cgImage: CGImage, playSound: Bool) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let pbItem = NSPasteboardItem()
        pbItem.setData(pngData, forType: .png)
        let provider = LazyTIFFPasteboardProvider(cgImage: cgImage)
        activePasteboardProvider = provider
        pbItem.setDataProvider(provider, forTypes: [.tiff])
        pasteboard.writeObjects([pbItem])
        if playSound {
            playShutterSound()
        }
    }

    private static let imagePasteboardExtensions: Set<String> = [
        "png", "jpg", "jpeg", "tiff", "heic", "webp",
    ]

    public func writeFileURLs(_ urls: [URL]) -> Int {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return 0 }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        if existing.count == 1 {
            let url = existing[0]
            let ext = url.pathExtension.lowercased()
            if Self.imagePasteboardExtensions.contains(ext) {
                let pbItem = NSPasteboardItem()
                pbItem.setString(url.absoluteString, forType: .fileURL)
                if let data = try? Data(contentsOf: url),
                   let source = CGImageSourceCreateWithData(data as CFData, nil),
                   let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    pbItem.setData(data, forType: .png)
                    let provider = LazyTIFFPasteboardProvider(cgImage: cgImage)
                    activePasteboardProvider = provider
                    pbItem.setDataProvider(provider, forTypes: [.tiff])
                }
                pasteboard.writeObjects([pbItem])
            } else {
                pasteboard.writeObjects([url as NSURL])
            }
            return 1
        }

        pasteboard.writeObjects(existing as [NSURL])
        return existing.count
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
}

@MainActor
public final class ScreenshotService {
    private let permissions: any PermissionChecking
    private let pasteboard: any PasteboardWriting

    public init(permissions: any PermissionChecking, pasteboard: any PasteboardWriting) {
        self.permissions = permissions
        self.pasteboard = pasteboard
    }

    /// Full-screen or region screenshot: composites underlying desktop (including any existing pinned screenshots!)
    /// + live annotations, encodes PNG & writes to disk off `@MainActor`, copies to macOS Clipboard lazily.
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
        let screenshotDir = settings.screenshotDirectoryPath

        Task { @MainActor in
            var backgroundImage: SendableCGImage? = nil
            if !isWhiteboard {
                do {
                    let captured = try await captureDisplayBackground(for: screen, excludedWindowNumbers: excludedWindowNumbers)
                    backgroundImage = SendableCGImage(image: captured)
                } catch {
                    let nsErr = error as NSError
                    // ScreenCaptureKit error -3801 (user declined TCC) or permission denial
                    if (nsErr.domain == SCStreamErrorDomain && nsErr.code == -3801) || !permissions.hasScreenRecordingPermission {
                        _ = permissions.requestScreenRecordingPermission()
                        completion?(.failure(ScreenshotError.screenRecordingPermissionRequired))
                    } else {
                        completion?(.failure(ScreenshotError.captureFailed(error.localizedDescription)))
                    }
                    return
                }
            }

            let encodeTask = Task.detached(priority: .userInitiated) { () -> Result<(SendableCGImage, Data, URL?), Error> in
                guard var fullImage = Self.renderCompositeImage(
                    size: screenSize,
                    scale: scale,
                    backgroundImage: backgroundImage?.image,
                    isWhiteboard: isWhiteboard,
                    items: items,
                    settings: settings,
                    now: now
                ) else {
                    return .failure(ScreenshotError.encodeFailed)
                }

                if let cropRect = cropRectInView {
                    let pixelRect = GeometryEngine.pixelCropRect(
                        forAppKitRect: cropRect,
                        inScreenSize: screenSize,
                        scale: Double(scale)
                    )
                    guard pixelRect.width >= 2, pixelRect.height >= 2,
                          let cropped = fullImage.cropping(to: pixelRect) else {
                        return .failure(ScreenshotError.cropOutOfBounds)
                    }
                    fullImage = cropped
                }

                guard let pngData = Self.encodePNG(from: fullImage) else {
                    return .failure(ScreenshotError.encodeFailed)
                }

                var savedURL: URL? = nil
                if saveToDisk {
                    do {
                        let dirPath = (screenshotDir as NSString).expandingTildeInPath
                        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
                        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                        let formatter = DateFormatter()
                        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                        let kind = isWhiteboard ? "Whiteboard" : (cropRectInView == nil ? "FullScreen" : "Region")
                        let fileURL = dirURL.appendingPathComponent("ScreenMark_\(kind)_\(formatter.string(from: Date())).png")
                        try pngData.write(to: fileURL)
                        savedURL = fileURL
                    } catch {
                        return .failure(error)
                    }
                }

                return .success((SendableCGImage(image: fullImage), pngData, savedURL))
            }

            switch await encodeTask.value {
            case .success(let (wrappedImage, pngData, savedURL)):
                let finalImage = wrappedImage.image
                if copyToClipboard {
                    pasteboard.writeImage(pngData: pngData, cgImage: finalImage, playSound: true)
                }
                completion?(.success(ScreenshotResult(
                    cgImage: finalImage,
                    pngData: pngData,
                    pixelWidth: finalImage.width,
                    pixelHeight: finalImage.height,
                    copiedToClipboard: copyToClipboard,
                    savedURL: savedURL
                )))
            case .failure(let error):
                completion?(.failure(error))
            }
        }
    }

    private func captureDisplayBackground(for screen: NSScreen, excludedWindowNumbers: Set<Int>) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let descriptor = DisplayCaptureDescriptor(
            displayID: screen.displayID,
            size: screen.frame.size,
            scale: screen.backingScaleFactor,
            items: []
        )
        return try await Self.captureDisplayBackground(
            descriptor: descriptor,
            content: content,
            excludedWindowNumbers: excludedWindowNumbers
        )
    }

    private nonisolated static func captureDisplayBackground(
        descriptor: DisplayCaptureDescriptor,
        content: SCShareableContent,
        excludedWindowNumbers: Set<Int>
    ) async throws -> CGImage {
        guard let display = content.displays.first(where: { $0.displayID == descriptor.displayID }) ?? content.displays.first else {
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
        config.width = Int(round(descriptor.size.width * descriptor.scale))
        config.height = Int(round(descriptor.size.height * descriptor.scale))
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private nonisolated static func encodePNG(from cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return data as Data
    }

    private nonisolated static func renderCompositeImage(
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

        let mosaicCache: MosaicPixelCache? = backgroundImage.map { bg in
            let cache = MosaicPixelCache()
            cache.setSource(bg)
            return cache
        }

        CanvasRenderer.renderAnnotations(
            in: ctx,
            items: items,
            draftItem: nil,
            selectionRect: nil,
            settings: settings,
            now: now,
            mosaicSourceImage: backgroundImage,
            mosaicCache: mosaicCache,
            canvasBounds: bounds
        )

        return ctx.makeImage()
    }

    /// Captures frozen display snapshots across all provided screens concurrently, fetching `SCShareableContent`
    /// only once so multi-display region capture and live mosaic initialization stay fast and synchronized.
    public func captureDisplaySnapshots(
        for screens: [NSScreen],
        document: AnnotationDocument? = nil,
        isWhiteboard: Bool = false,
        settings: AppSettings? = nil,
        excludedWindowNumbers: Set<Int> = []
    ) async throws -> [CGDirectDisplayID: CGImage] {
        guard !screens.isEmpty else { return [:] }

        let descriptors = screens.map { screen in
            DisplayCaptureDescriptor(
                displayID: screen.displayID,
                size: screen.frame.size,
                scale: screen.backingScaleFactor,
                items: document?.items(forDisplay: screen.displayID) ?? []
            )
        }
        let shouldComposite = (document != nil && settings != nil)
        let now = Date().timeIntervalSinceReferenceDate

        let sharedContent: SendableShareableContent?
        if !isWhiteboard {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                sharedContent = SendableShareableContent(content: content)
            } catch {
                let nsErr = error as NSError
                if (nsErr.domain == SCStreamErrorDomain && nsErr.code == -3801) || !permissions.hasScreenRecordingPermission {
                    _ = permissions.requestScreenRecordingPermission()
                    throw ScreenshotError.screenRecordingPermissionRequired
                }
                throw ScreenshotError.captureFailed(error.localizedDescription)
            }
        } else {
            sharedContent = nil
        }

        let results: [(CGDirectDisplayID, Result<SendableCGImage, Error>)] = await withTaskGroup(
            of: (CGDirectDisplayID, Result<SendableCGImage, Error>).self
        ) { group in
            for descriptor in descriptors {
                group.addTask {
                    do {
                        var bg: CGImage? = nil
                        if !isWhiteboard, let wrappedContent = sharedContent {
                            bg = try await Self.captureDisplayBackground(
                                descriptor: descriptor,
                                content: wrappedContent.content,
                                excludedWindowNumbers: excludedWindowNumbers
                            )
                        }

                        if shouldComposite, let settings {
                            guard let composite = Self.renderCompositeImage(
                                size: descriptor.size,
                                scale: descriptor.scale,
                                backgroundImage: bg,
                                isWhiteboard: isWhiteboard,
                                items: descriptor.items,
                                settings: settings,
                                now: now
                            ) else {
                                return (descriptor.displayID, .failure(ScreenshotError.encodeFailed))
                            }
                            return (descriptor.displayID, .success(SendableCGImage(image: composite)))
                        } else if let bg {
                            return (descriptor.displayID, .success(SendableCGImage(image: bg)))
                        } else {
                            return (descriptor.displayID, .failure(ScreenshotError.captureFailed(L10n.string("error.screenshot.screen_unavailable"))))
                        }
                    } catch {
                        return (descriptor.displayID, .failure(error))
                    }
                }
            }

            var collected: [(CGDirectDisplayID, Result<SendableCGImage, Error>)] = []
            for await entry in group {
                collected.append(entry)
            }
            return collected
        }

        var snapshots: [CGDirectDisplayID: CGImage] = [:]
        var firstError: Error?
        for (displayID, outcome) in results {
            switch outcome {
            case .success(let wrapped):
                snapshots[displayID] = wrapped.image
            case .failure(let err):
                if firstError == nil { firstError = err }
            }
        }

        if snapshots.isEmpty, let firstError {
            let nsErr = firstError as NSError
            if (nsErr.domain == SCStreamErrorDomain && nsErr.code == -3801) || !permissions.hasScreenRecordingPermission {
                _ = permissions.requestScreenRecordingPermission()
                throw ScreenshotError.screenRecordingPermissionRequired
            }
            if let screenshotErr = firstError as? ScreenshotError {
                throw screenshotErr
            }
            throw ScreenshotError.captureFailed(firstError.localizedDescription)
        }

        return snapshots
    }

    /// Captures a frozen display snapshot for a single screen.
    public func captureDisplaySnapshot(
        for screen: NSScreen,
        document: AnnotationDocument? = nil,
        isWhiteboard: Bool = false,
        settings: AppSettings? = nil,
        excludedWindowNumbers: Set<Int> = []
    ) async throws -> CGImage {
        let snapshots = try await captureDisplaySnapshots(
            for: [screen],
            document: document,
            isWhiteboard: isWhiteboard,
            settings: settings,
            excludedWindowNumbers: excludedWindowNumbers
        )
        guard let img = snapshots[screen.displayID] else {
            throw ScreenshotError.captureFailed(L10n.string("error.screenshot.screen_unavailable"))
        }
        return img
    }

    /// Composites region-capture annotations (including real pixel mosaic) onto a frozen display snapshot,
    /// crops to `cropRectInView`, encodes PNG & writes to disk off `@MainActor`, and writes to clipboard lazily.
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
    ) async throws -> ScreenshotResult {
        let wrappedSnapshot = SendableCGImage(image: snapshotImage)
        let now = Date().timeIntervalSinceReferenceDate
        let screenshotDir = settings.screenshotDirectoryPath

        let task = Task.detached(priority: .userInitiated) { () throws -> (SendableCGImage, Data, URL?) in
            guard let fullImage = Self.renderCompositeImage(
                size: screenSize,
                scale: scale,
                backgroundImage: wrappedSnapshot.image,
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

            guard let pngData = Self.encodePNG(from: cropped) else {
                throw ScreenshotError.encodeFailed
            }

            var savedURL: URL? = nil
            if let explicitSaveURL {
                try pngData.write(to: explicitSaveURL)
                savedURL = explicitSaveURL
            } else if saveToDisk {
                let dirPath = (screenshotDir as NSString).expandingTildeInPath
                let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
                try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                let fileURL = dirURL.appendingPathComponent("ScreenMark_Region_\(formatter.string(from: Date())).png")
                try pngData.write(to: fileURL)
                savedURL = fileURL
            }

            return (SendableCGImage(image: cropped), pngData, savedURL)
        }

        let (wrappedCropped, pngData, savedURL) = try await task.value
        let cropped = wrappedCropped.image

        if copyToClipboard {
            pasteboard.writeImage(pngData: pngData, cgImage: cropped, playSound: true)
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
