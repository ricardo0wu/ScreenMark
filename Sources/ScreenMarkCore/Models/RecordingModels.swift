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

/// Parses ScreenCaptureKit sample-buffer attachments for video frame gating (testable without CMSampleBuffer).
public enum RecordingScreenCaptureFrameGate: Sendable {
    /// `SCFrameStatus.complete` — only complete frames carry displayable pixels.
    public static let completeStatusRawValue = 0

    /// Status is stored as `Int` or `NSNumber`, never as `SCFrameStatus` in attachments.
    public static func statusRawValue(from attachment: [AnyHashable: Any], statusKey: AnyHashable) -> Int? {
        guard let value = attachment[statusKey] else { return nil }
        if let intValue = value as? Int { return intValue }
        if let number = value as? NSNumber { return number.intValue }
        return nil
    }

    public static func isCompleteFrame(statusRaw: Int?) -> Bool {
        guard let statusRaw else { return true }
        return statusRaw == completeStatusRawValue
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

    /// Moves `original` by `(deltaX, deltaY)` in display points, locking `width`/`height` and clamping origin inside `displaySize`.
    public static func clampedMovedRect(
        original: Rect2D,
        deltaX: Double,
        deltaY: Double,
        displaySize: CGSize
    ) -> Rect2D {
        let displayW = Double(displaySize.width)
        let displayH = Double(displaySize.height)
        let w = original.width
        let h = original.height
        let maxX = max(0, displayW - w)
        let maxY = max(0, displayH - h)
        let x = min(max(original.x + deltaX, 0), maxX)
        let y = min(max(original.y + deltaY, 0), maxY)
        return Rect2D(x: x, y: y, width: w, height: h)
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

// MARK: - Writer timeline (monotonic output PTS in seconds)

public struct RecordingMonotonicTimeline: Sendable, Equatable {
    public private(set) var sessionStartSeconds: Double?
    public private(set) var lastVideoSeconds: Double?
    public private(set) var lastAudioSeconds: Double?

    public var hasStartedSession: Bool { sessionStartSeconds != nil }

    public init() {}

    public mutating func reset() {
        sessionStartSeconds = nil
        lastVideoSeconds = nil
        lastAudioSeconds = nil
    }

    /// Accept a video frame PTS (seconds). Returns output timeline seconds, or `nil` if the frame must be dropped.
    @discardableResult
    public mutating func acceptVideo(_ sourceSeconds: Double) -> Double? {
        if let last = lastVideoSeconds, sourceSeconds <= last + 1e-9 {
            return nil
        }
        lastVideoSeconds = sourceSeconds
        if sessionStartSeconds == nil {
            sessionStartSeconds = sourceSeconds
        }
        return sourceSeconds
    }

    /// Accept audio only after the writer session has started on the first video frame.
    @discardableResult
    public mutating func acceptAudio(_ sourceSeconds: Double) -> Double? {
        guard let start = sessionStartSeconds else { return nil }
        if sourceSeconds + 1e-9 < start { return nil }
        if let last = lastAudioSeconds, sourceSeconds <= last + 1e-9 {
            return nil
        }
        lastAudioSeconds = sourceSeconds
        return sourceSeconds
    }
}

// MARK: - PCM decode & mix helpers (testable without AVFoundation)

public struct RecordingStereoPCM: Sendable, Equatable {
    public var left: [Float]
    public var right: [Float]

    public init(left: [Float], right: [Float]) {
        self.left = left
        self.right = right
    }

    public var frameCount: Int { min(left.count, right.count) }

    public var peakMagnitude: Float {
        var peak: Float = 0
        for i in 0..<frameCount {
            peak = max(peak, abs(left[i]), abs(right[i]))
        }
        return peak
    }
}

public enum RecordingAudioPCM: Sendable {
    public static func stereoFromInterleavedFloat32(_ interleaved: [Float]) -> RecordingStereoPCM? {
        guard interleaved.count >= 2, interleaved.count % 2 == 0 else { return nil }
        let frames = interleaved.count / 2
        var left = [Float]()
        var right = [Float]()
        left.reserveCapacity(frames)
        right.reserveCapacity(frames)
        for i in 0..<frames {
            left.append(interleaved[i * 2])
            right.append(interleaved[i * 2 + 1])
        }
        return RecordingStereoPCM(left: left, right: right)
    }

    public static func stereoFromPlanarFloat32(left: [Float], right: [Float]) -> RecordingStereoPCM? {
        guard !left.isEmpty, left.count == right.count else { return nil }
        return RecordingStereoPCM(left: left, right: right)
    }

    public static func stereoFromInterleavedInt16(_ interleaved: [Int16]) -> RecordingStereoPCM? {
        guard interleaved.count >= 2, interleaved.count % 2 == 0 else { return nil }
        let frames = interleaved.count / 2
        let scale: Float = 1.0 / Float(Int16.max)
        var left = [Float]()
        var right = [Float]()
        left.reserveCapacity(frames)
        right.reserveCapacity(frames)
        for i in 0..<frames {
            left.append(Float(interleaved[i * 2]) * scale)
            right.append(Float(interleaved[i * 2 + 1]) * scale)
        }
        return RecordingStereoPCM(left: left, right: right)
    }

    public static func upmixMonoToStereo(_ mono: [Float]) -> RecordingStereoPCM {
        RecordingStereoPCM(left: mono, right: mono)
    }

  /// Decode raw PCM bytes into canonical stereo Float32 (48 kHz framing assumed by caller).
    public static func decode(
        data: Data,
        channelCount: Int,
        bitsPerChannel: Int,
        isFloat: Bool,
        isPlanar: Bool
    ) -> RecordingStereoPCM? {
        guard channelCount >= 1, bitsPerChannel == 16 || bitsPerChannel == 32 else { return nil }
        if isFloat {
            let floats: [Float] = data.withUnsafeBytes { raw in
                let buf = raw.bindMemory(to: Float.self)
                return Array(buf)
            }
            if isPlanar {
                guard channelCount >= 2 else {
                    return upmixMonoToStereo(floats)
                }
                let frames = floats.count / channelCount
                guard frames > 0 else { return nil }
                var left = [Float]()
                var right = [Float]()
                left.reserveCapacity(frames)
                right.reserveCapacity(frames)
                for i in 0..<frames {
                    left.append(floats[i])
                    right.append(floats[i + frames])
                }
                return RecordingStereoPCM(left: left, right: right)
            }
            if channelCount == 1 {
                return upmixMonoToStereo(floats)
            }
            return stereoFromInterleavedFloat32(floats)
        }
        let samples: [Int16] = data.withUnsafeBytes { raw in
            let buf = raw.bindMemory(to: Int16.self)
            return Array(buf)
        }
        if channelCount == 1 {
            let mono = samples.map { Float($0) / Float(Int16.max) }
            return upmixMonoToStereo(mono)
        }
        return stereoFromInterleavedInt16(samples)
    }
}

/// Bounded FIFO for pairing ScreenCaptureKit system-audio chunks with microphone callbacks.
public struct RecordingStereoPCMRingBuffer: Sendable {
    public struct Entry: Sendable, Equatable {
        public var pcm: RecordingStereoPCM
        public var timestampSeconds: Double
        public init(pcm: RecordingStereoPCM, timestampSeconds: Double) {
            self.pcm = pcm
            self.timestampSeconds = timestampSeconds
        }
    }

    public let capacity: Int
    private var entries: [Entry]

    public init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
        self.entries = []
    }

    public var isEmpty: Bool { entries.isEmpty }

    public mutating func push(_ entry: Entry) {
        entries.append(entry)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    public mutating func pop() -> Entry? {
        guard !entries.isEmpty else { return nil }
        return entries.removeFirst()
    }

    public mutating func clear() {
        entries.removeAll()
    }
}