import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenMarkCore

@MainActor
public final class MagnifierCaptureService {
    public private(set) var latestImage: CGImage?
    public private(set) var lastError: String?

    private var isCapturing = false
    private var lastCaptureTime: TimeInterval = 0
    private let minInterval: TimeInterval = 1.0 / 30.0
    private var cachedContent: SCShareableContent?
    private var lastContentFetchTime: TimeInterval = 0

    public init() {}

    public func reset() {
        latestImage = nil
        lastError = nil
        cachedContent = nil
    }

    public func requestFrame(
        atGlobalCursor cursor: Point2D,
        on screen: NSScreen,
        lensSize: Double,
        zoomLevel: Double,
        onUpdated: @escaping @MainActor () -> Void
    ) {
        let now = Date().timeIntervalSinceReferenceDate
        guard !isCapturing, (now - lastCaptureTime) >= minInterval else { return }

        guard PermissionsService.shared.hasScreenRecordingPermission else {
            latestImage = nil
            lastError = "Screen Recording permission required"
            return
        }

        isCapturing = true
        lastCaptureTime = now

        let displayID = screen.displayID
        let screenFrame = screen.frame
        let scale = screen.backingScaleFactor
        let clampedZoom = max(1.2, min(zoomLevel, 6.0))
        let sourceSizePts = max(24.0, lensSize / clampedZoom)

        // Convert AppKit bottom-left coordinates on this screen to ScreenCaptureKit top-left coordinates within the display
        let localX = cursor.x - Double(screenFrame.origin.x)
        let localYFromBottom = cursor.y - Double(screenFrame.origin.y)
        let localYFromTop = Double(screenFrame.height) - localYFromBottom

        let effectiveSourceSize = min(sourceSizePts, Double(min(screenFrame.width, screenFrame.height)))
        let maxX = max(0.0, Double(screenFrame.width) - effectiveSourceSize)
        let maxY = max(0.0, Double(screenFrame.height) - effectiveSourceSize)
        let clampedOriginX = min(max(localX - effectiveSourceSize / 2.0, 0.0), maxX)
        let clampedOriginY = min(max(localYFromTop - effectiveSourceSize / 2.0, 0.0), maxY)
        let clampedSourceRect = CGRect(
            x: clampedOriginX,
            y: clampedOriginY,
            width: effectiveSourceSize,
            height: effectiveSourceSize
        )

        guard clampedSourceRect.width > 4 && clampedSourceRect.height > 4 else {
            isCapturing = false
            return
        }

        let targetPixelSize = Int(round(lensSize * Double(scale)))

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isCapturing = false }

            do {
                let content: SCShareableContent
                let fetchNow = Date().timeIntervalSinceReferenceDate
                if let existing = self.cachedContent, (fetchNow - self.lastContentFetchTime) < 4.0 {
                    content = existing
                } else {
                    content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    self.cachedContent = content
                    self.lastContentFetchTime = fetchNow
                }

                guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
                    return
                }

                let ownPID = ProcessInfo.processInfo.processIdentifier
                let excludedApps = content.applications.filter { $0.processID == ownPID }
                let filter = SCContentFilter(
                    display: display,
                    excludingApplications: excludedApps,
                    exceptingWindows: []
                )

                let config = SCStreamConfiguration()
                config.sourceRect = clampedSourceRect
                config.width = max(64, min(targetPixelSize, 1200))
                config.height = max(64, min(targetPixelSize, 1200))
                config.scalesToFit = true
                config.showsCursor = false

                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                self.latestImage = image
                self.lastError = nil
                onUpdated()
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }
}

public extension NSScreen {
    var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        if let number = deviceDescription[key] as? NSNumber {
            return CGDirectDisplayID(number.uint32Value)
        }
        return CGMainDisplayID()
    }
}
