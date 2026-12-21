import Foundation

public struct RecordingAudioConfig: Codable, Equatable, Sendable {
    public var captureSystemAudio: Bool
    public var captureMicrophone: Bool
    public var showCursor: Bool
    public var framesPerSecond: Int

    public init(
        captureSystemAudio: Bool = true,
        captureMicrophone: Bool = false,
        showCursor: Bool = true,
        framesPerSecond: Int = 30
    ) {
        self.captureSystemAudio = captureSystemAudio
        self.captureMicrophone = captureMicrophone
        self.showCursor = showCursor
        self.framesPerSecond = framesPerSecond
    }
}

public struct RecordingSourceRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct RecordingPixelSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public enum RecordingGeometry: Sendable {
    /// Converts display-local AppKit rect (bottom-left origin) to ScreenCaptureKit `sourceRect` (top-left, points)
    /// and even Retina pixel output dimensions for H.264.
    public static func layout(
        selectionRect: Rect2D,
        displaySize: CGSize,
        backingScaleFactor: Double
    ) -> (sourceRect: RecordingSourceRect, pixelSize: RecordingPixelSize) {
        let displayW = Double(displaySize.width)
        let displayH = Double(displaySize.height)

        var clamped = selectionRect
        let bounds = Rect2D(x: 0, y: 0, width: displayW, height: displayH)
        let ix = max(clamped.minX, bounds.minX)
        let iy = max(clamped.minY, bounds.minY)
        let ax = min(clamped.maxX, bounds.maxX)
        let ay = min(clamped.maxY, bounds.maxY)
        if ax > ix, ay > iy {
            clamped = Rect2D(x: ix, y: iy, width: ax - ix, height: ay - iy)
        } else {
            clamped = Rect2D(x: 0, y: 0, width: 2, height: 2)
        }

        let sourceX = clamped.minX
        let sourceY = displayH - clamped.maxY
        let sourceW = max(2, clamped.width)
        let sourceH = max(2, clamped.height)

        let scale = max(1.0, backingScaleFactor)
        let pixelW = evenPixelDimension(clamped.width * scale)
        let pixelH = evenPixelDimension(clamped.height * scale)

        return (
            RecordingSourceRect(x: sourceX, y: sourceY, width: sourceW, height: sourceH),
            RecordingPixelSize(width: pixelW, height: pixelH)
        )
    }

    public static func evenPixelDimension(_ value: Double) -> Int {
        let rounded = max(2, Int(round(value)))
        return rounded % 2 == 0 ? rounded : rounded - 1
    }
}

/// Tracks elapsed wall-clock time with pause intervals for HUD display and CMTime offsets on resume.
public struct RecordingSessionClock: Equatable, Sendable {
    public private(set) var startedAt: TimeInterval?
    public private(set) var pausedAt: TimeInterval?
    public private(set) var accumulatedPause: TimeInterval = 0
    public private(set) var timelineOffset: TimeInterval = 0

    public init() {}

    public mutating func start(at now: TimeInterval) {
        startedAt = now
        pausedAt = nil
        accumulatedPause = 0
        timelineOffset = 0
    }

    public mutating func pause(at now: TimeInterval) {
        guard startedAt != nil, pausedAt == nil else { return }
        pausedAt = now
    }

    public mutating func resume(at now: TimeInterval) {
        guard let pauseStart = pausedAt else { return }
        let gap = now - pauseStart
        accumulatedPause += gap
        timelineOffset += gap
        pausedAt = nil
    }

    public func isPaused(at now: TimeInterval) -> Bool {
        pausedAt != nil
    }

    public func elapsed(at now: TimeInterval) -> TimeInterval {
        guard let start = startedAt else { return 0 }
        let end = pausedAt ?? now
        return max(0, end - start - accumulatedPause)
    }

    /// Additional shift applied to incoming media timestamps after each resume.
    public func mediaTimestampOffset(at now: TimeInterval) -> TimeInterval {
        timelineOffset
    }
}

public enum RecordingOutputNaming: Sendable {
    public static func makeFilename(date: Date = Date(), calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let y = comps.year ?? 1970
        let mo = comps.month ?? 1
        let d = comps.day ?? 1
        let h = comps.hour ?? 0
        let mi = comps.minute ?? 0
        let s = comps.second ?? 0
        return String(format: "ScreenMark_Rec_%04d%02d%02d_%02d%02d%02d.mp4", y, mo, d, h, mi, s)
    }

    public static func resolveUniqueURL(in directory: URL, baseFilename: String, fileManager: FileManager = .default) -> URL {
        let ext = (baseFilename as NSString).pathExtension
        let stem = (baseFilename as NSString).deletingPathExtension
        var candidate = directory.appendingPathComponent(baseFilename)
        var index = 1
        while fileManager.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }
}

/// Mixes stereo Float32 PCM frames with soft clamping for system audio + microphone into one stream.
public enum AudioSampleMixer: Sendable {
    public static let softClipThreshold: Float = 0.92

    public static func mixStereo(leftA: [Float], rightA: [Float], leftB: [Float], rightB: [Float]) -> (left: [Float], right: [Float]) {
        let count = min(leftA.count, rightA.count, leftB.count, rightB.count)
        guard count > 0 else { return ([], []) }
        var left = [Float]()
        var right = [Float]()
        left.reserveCapacity(count)
        right.reserveCapacity(count)
        for i in 0..<count {
            left.append(softClip(leftA[i] + leftB[i]))
            right.append(softClip(rightA[i] + rightB[i]))
        }
        return (left, right)
    }

    public static func softClip(_ sample: Float) -> Float {
        let x = sample
        if x > softClipThreshold {
            return softClipThreshold + (1 - softClipThreshold) * tanh((x - softClipThreshold) / (1 - softClipThreshold))
        }
        if x < -softClipThreshold {
            return -softClipThreshold + (1 - softClipThreshold) * tanh((x + softClipThreshold) / (1 - softClipThreshold))
        }
        return x
    }

    public static func clampStereo(left: inout [Float], right: inout [Float]) {
        for i in 0..<min(left.count, right.count) {
            left[i] = softClip(left[i])
            right[i] = softClip(right[i])
        }
    }
}

private func tanh(_ x: Float) -> Float {
    Float(Darwin.tanh(Double(x)))
}