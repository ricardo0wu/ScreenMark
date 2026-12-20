import AppKit
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenMarkCore

private struct SendableMagnifierImage: @unchecked Sendable {
    let image: CGImage
}

private final class MagnifierStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let onFrame: @Sendable (SendableMagnifierImage) -> Void
    private let onStreamError: @Sendable (Error) -> Void

    init(
        onFrame: @escaping @Sendable (SendableMagnifierImage) -> Void,
        onStreamError: @escaping @Sendable (Error) -> Void
    ) {
        self.onFrame = onFrame
        self.onStreamError = onStreamError
        super.init()
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen,
              sampleBuffer.isValid,
              let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        let ciImage = CIImage(cvPixelBuffer: imageBuffer)
        let extent = ciImage.extent
        guard !extent.isEmpty,
              let cgImage = ciContext.createCGImage(ciImage, from: extent) else {
            return
        }
        onFrame(SendableMagnifierImage(image: cgImage))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamError(error)
    }
}

@MainActor
public final class MagnifierCaptureService {
    public private(set) var latestImage: CGImage?
    public private(set) var lastError: String?

    private var activeStream: SCStream?
    private var streamOutput: MagnifierStreamOutput?
    private var requestedDisplayID: CGDirectDisplayID?
    private var lastAppliedSourceRect: CGRect = .null
    private var lastAppliedPixelSize: Int = 0
    private var isStartingStream: Bool = false
    private var isUpdatingConfig: Bool = false
    private var pendingConfigUpdate: (sourceRect: CGRect, pixelSize: Int)?
    private var streamFailedFallbackMode: Bool = false
    private var streamGeneration: UInt64 = 0

    private var onUpdatedCallback: (@MainActor () -> Void)?

    // Fallback screenshot polling state (used only if SCStream fails to start)
    private var isCapturingFallback = false
    private var lastFallbackTime: TimeInterval = 0
    private let fallbackMinInterval: TimeInterval = 1.0 / 30.0
    private var cachedContent: SCShareableContent?
    private var lastContentFetchTime: TimeInterval = 0

    private let streamQueue = DispatchQueue(label: "com.screenmark.magnifier.stream", qos: .userInteractive)

    public init() {}

    /// Converts an AppKit global cursor point on `screenFrame` (bottom-left origin, possibly negative
    /// for secondary displays left/below main) into a clamped ScreenCaptureKit display-local
    /// `sourceRect` (top-left origin, points).
    public static func computeSourceRect(
        cursor: Point2D,
        screenFrame: CGRect,
        lensSize: Double,
        zoomLevel: Double
    ) -> CGRect {
        let clampedZoom = max(1.2, min(zoomLevel, 6.0))
        let sourceSizePts = max(24.0, lensSize / clampedZoom)

        let localX = cursor.x - Double(screenFrame.origin.x)
        let localYFromBottom = cursor.y - Double(screenFrame.origin.y)
        let localYFromTop = Double(screenFrame.height) - localYFromBottom

        let effectiveSourceSize = min(sourceSizePts, Double(min(screenFrame.width, screenFrame.height)))
        let maxX = max(0.0, Double(screenFrame.width) - effectiveSourceSize)
        let maxY = max(0.0, Double(screenFrame.height) - effectiveSourceSize)
        let clampedOriginX = min(max(localX - effectiveSourceSize / 2.0, 0.0), maxX)
        let clampedOriginY = min(max(localYFromTop - effectiveSourceSize / 2.0, 0.0), maxY)
        return CGRect(
            x: clampedOriginX,
            y: clampedOriginY,
            width: effectiveSourceSize,
            height: effectiveSourceSize
        )
    }

    public func reset() {
        stopActiveStream()
        requestedDisplayID = nil
        lastError = nil
        cachedContent = nil
        streamFailedFallbackMode = false
        onUpdatedCallback = nil
    }

    public func requestFrame(
        atGlobalCursor cursor: Point2D,
        on screen: NSScreen,
        lensSize: Double,
        zoomLevel: Double,
        onUpdated: @escaping @MainActor () -> Void
    ) {
        self.onUpdatedCallback = onUpdated

        let displayID = screen.displayID
        let screenFrame = screen.frame
        let scale = screen.backingScaleFactor
        let clampedSourceRect = Self.computeSourceRect(
            cursor: cursor,
            screenFrame: screenFrame,
            lensSize: lensSize,
            zoomLevel: zoomLevel
        )

        guard clampedSourceRect.width > 4 && clampedSourceRect.height > 4 else {
            return
        }

        let targetPixelSize = Int(min(1200, max(64, round(lensSize * Double(scale)))))
        if requestedDisplayID != displayID {
            // A start, config change or fallback snapshot on the previous display may still be in flight.
            stopActiveStream()
            requestedDisplayID = displayID
            streamFailedFallbackMode = false
            if cachedContent?.displays.contains(where: { $0.displayID == displayID }) != true {
                cachedContent = nil
            }
        }

        if streamFailedFallbackMode {
            requestFallbackSnapshot(
                displayID: displayID,
                sourceRect: clampedSourceRect,
                targetPixelSize: targetPixelSize,
                onUpdated: onUpdated
            )
            return
        }

        // Start (or restart for a new display) a persistent hardware-accelerated SCStream
        if activeStream == nil {
            guard !isStartingStream else {
                pendingConfigUpdate = (clampedSourceRect, targetPixelSize)
                return
            }
            startStream(
                for: displayID,
                sourceRect: clampedSourceRect,
                targetPixelSize: targetPixelSize
            )
            return
        }

        // Stream already active on this display -> dynamically update sourceRect if cursor/lens changed
        let rectChanged =
            lastAppliedSourceRect.isNull ||
            abs(clampedSourceRect.origin.x - lastAppliedSourceRect.origin.x) > 0.5 ||
            abs(clampedSourceRect.origin.y - lastAppliedSourceRect.origin.y) > 0.5 ||
            abs(clampedSourceRect.width - lastAppliedSourceRect.width) > 0.5 ||
            abs(clampedSourceRect.height - lastAppliedSourceRect.height) > 0.5
        let sizeChanged = abs(targetPixelSize - lastAppliedPixelSize) > 2

        guard rectChanged || sizeChanged else {
            pendingConfigUpdate = nil
            return
        }

        if isUpdatingConfig {
            pendingConfigUpdate = (clampedSourceRect, targetPixelSize)
            return
        }

        applyStreamConfigUpdate(sourceRect: clampedSourceRect, pixelSize: targetPixelSize)
    }

    private func startStream(
        for displayID: CGDirectDisplayID,
        sourceRect: CGRect,
        targetPixelSize: Int
    ) {
        isStartingStream = true
        let gen = streamGeneration

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.streamGeneration == gen { self.isStartingStream = false }
            }

            do {
                let content = try await self.fetchShareableContent()
                guard self.streamGeneration == gen else { return }
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                    self.streamFailedFallbackMode = true
                    return
                }

                let ownPID = ProcessInfo.processInfo.processIdentifier
                let excludedApps = content.applications.filter { $0.processID == ownPID }
                let filter = SCContentFilter(
                    display: display,
                    excludingApplications: excludedApps,
                    exceptingWindows: []
                )

                let config = self.makeStreamConfiguration(sourceRect: sourceRect, pixelSize: targetPixelSize)
                let output = MagnifierStreamOutput(
                    onFrame: { [weak self] wrapped in
                        Task { @MainActor [weak self] in
                            guard let self, self.streamGeneration == gen else { return }
                            self.latestImage = wrapped.image
                            self.lastError = nil
                            self.onUpdatedCallback?()
                        }
                    },
                    onStreamError: { [weak self] error in
                        Task { @MainActor [weak self] in
                            guard let self, self.streamGeneration == gen else { return }
                            self.lastError = error.localizedDescription
                            self.stopActiveStream()
                            self.streamFailedFallbackMode = true
                        }
                    }
                )

                let stream = SCStream(filter: filter, configuration: config, delegate: output)
                try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: self.streamQueue)
                try await stream.startCapture()

                guard self.streamGeneration == gen else {
                    try? await stream.stopCapture()
                    return
                }

                self.activeStream = stream
                self.streamOutput = output
                self.lastAppliedSourceRect = sourceRect
                self.lastAppliedPixelSize = targetPixelSize
                self.lastError = nil

                if let pending = self.pendingConfigUpdate {
                    self.pendingConfigUpdate = nil
                    self.applyStreamConfigUpdate(sourceRect: pending.sourceRect, pixelSize: pending.pixelSize)
                }
            } catch {
                guard self.streamGeneration == gen else { return }
                self.lastError = error.localizedDescription
                self.stopActiveStream()
                self.streamFailedFallbackMode = true
                if let cb = self.onUpdatedCallback {
                    self.requestFallbackSnapshot(
                        displayID: displayID,
                        sourceRect: sourceRect,
                        targetPixelSize: targetPixelSize,
                        onUpdated: cb
                    )
                }
            }
        }
    }

    private func applyStreamConfigUpdate(sourceRect: CGRect, pixelSize: Int) {
        guard let stream = activeStream else { return }
        isUpdatingConfig = true
        lastAppliedSourceRect = sourceRect
        lastAppliedPixelSize = pixelSize
        let gen = streamGeneration
        let config = makeStreamConfiguration(sourceRect: sourceRect, pixelSize: pixelSize)

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.streamGeneration == gen { self.isUpdatingConfig = false }
                if self.streamGeneration == gen, let pending = self.pendingConfigUpdate {
                    self.pendingConfigUpdate = nil
                    self.applyStreamConfigUpdate(sourceRect: pending.sourceRect, pixelSize: pending.pixelSize)
                }
            }
            do {
                try await stream.updateConfiguration(config)
            } catch {
                guard self.streamGeneration == gen else { return }
                self.lastError = error.localizedDescription
                self.stopActiveStream()
                self.streamFailedFallbackMode = true
            }
        }
    }

    private func makeStreamConfiguration(sourceRect: CGRect, pixelSize: Int) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = pixelSize
        config.height = pixelSize
        config.scalesToFit = true
        config.showsCursor = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 3
        return config
    }

    private func stopActiveStream() {
        streamGeneration &+= 1
        let streamToStop = activeStream
        activeStream = nil
        streamOutput = nil
        latestImage = nil
        pendingConfigUpdate = nil
        isCapturingFallback = false
        lastFallbackTime = 0
        lastAppliedSourceRect = .null
        lastAppliedPixelSize = 0
        isStartingStream = false
        isUpdatingConfig = false
        if let streamToStop {
            Task {
                try? await streamToStop.stopCapture()
            }
        }
    }

    private func fetchShareableContent() async throws -> SCShareableContent {
        let fetchNow = Date().timeIntervalSinceReferenceDate
        if let existing = cachedContent, (fetchNow - lastContentFetchTime) < 4.0 {
            return existing
        }
        let gen = streamGeneration
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard streamGeneration == gen else { throw CancellationError() }
        cachedContent = content
        lastContentFetchTime = fetchNow
        return content
    }

    private func requestFallbackSnapshot(
        displayID: CGDirectDisplayID,
        sourceRect: CGRect,
        targetPixelSize: Int,
        onUpdated: @escaping @MainActor () -> Void
    ) {
        let now = Date().timeIntervalSinceReferenceDate
        guard !isCapturingFallback, (now - lastFallbackTime) >= fallbackMinInterval else { return }
        isCapturingFallback = true
        lastFallbackTime = now
        let gen = streamGeneration

        Task { @MainActor [weak self] in
            guard let self, self.streamGeneration == gen else { return }
            defer {
                if self.streamGeneration == gen { self.isCapturingFallback = false }
            }
            do {
                let content = try await self.fetchShareableContent()
                guard self.streamGeneration == gen,
                      let display = content.displays.first(where: { $0.displayID == displayID }) else {
                    return
                }
                let ownPID = ProcessInfo.processInfo.processIdentifier
                let excludedApps = content.applications.filter { $0.processID == ownPID }
                let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
                let config = SCStreamConfiguration()
                config.sourceRect = sourceRect
                config.width = targetPixelSize
                config.height = targetPixelSize
                config.scalesToFit = true
                config.showsCursor = false

                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard self.streamGeneration == gen else { return }
                self.latestImage = image
                self.lastError = nil
                onUpdated()
            } catch {
                guard self.streamGeneration == gen else { return }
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
