import AppKit
@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import ScreenMarkCore

public struct RecordingSelfCheckSummary: Encodable, Sendable {
    public let ok: Bool
    public let filePath: String
    public let fileSizeBytes: Int64
    public let durationSeconds: Double
    public let videoTrackCount: Int
    public let naturalWidth: Double
    public let naturalHeight: Double
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let regionUpdateApplied: Bool
}

public enum RecordingSelfCheckError: LocalizedError {
    case noMainScreen
    case validationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noMainScreen:
            return "No main NSScreen available for recording self-check"
        case .validationFailed(let detail):
            return detail
        }
    }
}

@MainActor
public enum RecordingSelfCheck {
    /// Records from a 640×480 region on the main display, applies a mid-recording `updateRegion` pan, then validates output.
    public static func run(outputURL: URL) async throws -> RecordingSelfCheckSummary {
        guard let screen = NSScreen.main else {
            throw RecordingSelfCheckError.noMainScreen
        }

        let width = 640.0
        let height = 480.0
        let displayW = Double(screen.frame.width)
        let displayH = Double(screen.frame.height)
        var selectionRect = Rect2D(
            x: max(0, (displayW - width) / 2),
            y: max(0, (displayH - height) / 2),
            width: width,
            height: height
        )

        let audioConfig = RecordingAudioConfig(
            captureSystemAudio: true,
            captureMicrophone: false,
            showCursor: true,
            framesPerSecond: 30
        )

        let service = ScreenRecordingService(permissions: PermissionsService.shared)
        try await service.start(
            screen: screen,
            selectionRect: selectionRect,
            audioConfig: audioConfig,
            excludedWindowNumbers: [],
            outputURL: outputURL
        )
        try await Task.sleep(for: .seconds(0.7))

        selectionRect = RecordingGeometry.clampedMovedRect(
            original: selectionRect,
            deltaX: 80,
            deltaY: 40,
            displaySize: screen.frame.size
        )
        try await service.updateRegion(selectionRect, isFinal: true)
        try await Task.sleep(for: .seconds(0.8))
        let result = try await service.stop()
        return try await validate(outputURL: result.fileURL, result: result, regionUpdateApplied: true)
    }

    private static func validate(
        outputURL: URL,
        result: RecordingResult,
        regionUpdateApplied: Bool
    ) async throws -> RecordingSelfCheckSummary {
        guard FileManager.default.fileExists(atPath: outputURL.path) else {
            throw RecordingSelfCheckError.validationFailed("Output file missing at \(outputURL.path)")
        }
        guard result.fileSizeBytes > 0 else {
            throw RecordingSelfCheckError.validationFailed("fileSize must be > 0")
        }

        let asset = AVURLAsset(url: outputURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else {
            throw RecordingSelfCheckError.validationFailed("No .video tracks in output")
        }
        let duration = try await asset.load(.duration)
        let durationSeconds = CMTimeGetSeconds(duration)
        guard durationSeconds.isFinite, durationSeconds > 1.0 else {
            throw RecordingSelfCheckError.validationFailed("duration must be > 1.0s, got \(durationSeconds)")
        }
        let naturalSize = try await tracks[0].load(.naturalSize)
        guard naturalSize.width > 0, naturalSize.height > 0 else {
            throw RecordingSelfCheckError.validationFailed("naturalSize must be non-zero")
        }

        return RecordingSelfCheckSummary(
            ok: true,
            filePath: outputURL.path,
            fileSizeBytes: result.fileSizeBytes,
            durationSeconds: durationSeconds,
            videoTrackCount: tracks.count,
            naturalWidth: Double(naturalSize.width),
            naturalHeight: Double(naturalSize.height),
            pixelWidth: result.pixelWidth,
            pixelHeight: result.pixelHeight,
            regionUpdateApplied: regionUpdateApplied
        )
    }
}