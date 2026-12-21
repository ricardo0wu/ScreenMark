import AppKit
import AVFoundation
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenMarkCore

public struct RecordingResult: Sendable {
    public let fileURL: URL
    public let duration: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let fileSizeBytes: Int64
}

public enum RecordingServiceError: LocalizedError, Equatable {
    case screenRecordingPermissionRequired
    case microphonePermissionDenied
    case noDisplay
    case writerFailed(String)
    case streamFailed(String)
    case notRecording
    case alreadyRecording

    public var errorDescription: String? {
        switch self {
        case .screenRecordingPermissionRequired:
            return L10n.string("error.recording.screen_permission_required")
        case .microphonePermissionDenied:
            return L10n.string("error.recording.microphone_denied")
        case .noDisplay:
            return L10n.string("error.recording.no_display")
        case .writerFailed(let detail):
            return L10n.format("error.recording.writer_failed", detail)
        case .streamFailed(let detail):
            return L10n.format("error.recording.stream_failed", detail)
        case .notRecording:
            return L10n.string("error.recording.not_active")
        case .alreadyRecording:
            return L10n.string("error.recording.already_active")
        }
    }
}

@MainActor
public protocol ScreenRecordingServicing: AnyObject {
    var isRecording: Bool { get }
    var isPaused: Bool { get }
    func start(
        screen: NSScreen,
        selectionRect: Rect2D,
        audioConfig: RecordingAudioConfig,
        excludedWindowNumbers: Set<Int>,
        outputURL: URL
    ) async throws
    func pause() async
    func resume() async
    func stop() async throws -> RecordingResult
    func cancel() async
}

private struct UncheckedSendableAVAssetWriter: @unchecked Sendable {
    let writer: AVAssetWriter
}

private struct UncheckedSendableSampleBuffer: @unchecked Sendable {
    let buffer: CMSampleBuffer
}

private final class RecordingStreamBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    weak var owner: ScreenRecordingService?
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        let boxed = UncheckedSendableSampleBuffer(buffer: sampleBuffer)
        let type = outputType
        DispatchQueue.main.async { [weak self] in
            self?.owner?.handleSampleBuffer(boxed.buffer, type: type)
        }
    }
}

@MainActor
public final class ScreenRecordingService: ScreenRecordingServicing {
    private let permissions: any PermissionChecking
    private var stream: SCStream?
    private var streamBridge = RecordingStreamBridge()
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var outputURL: URL?
    private var pixelWidth = 0
    private var pixelHeight = 0
    private var sessionClock = RecordingSessionClock()
    private var isPausedInternal = false
    private var sessionStarted = false
    private var audioNeedsMix = false
    private var pendingSystemAudio: CMSampleBuffer?
    private var captureMic = false

    private var micSession: AVCaptureSession?
    private var micOutput: AVCaptureAudioDataOutput?
    private let micQueue = DispatchQueue(label: "com.screenmark.recording.mic")
    private var lastVideoPTS: CMTime = .zero

    public private(set) var isRecording = false
    public var isPaused: Bool { isPausedInternal }

    public init(permissions: any PermissionChecking) {
        self.permissions = permissions
        streamBridge.owner = self
    }

    public func start(
        screen: NSScreen,
        selectionRect: Rect2D,
        audioConfig: RecordingAudioConfig,
        excludedWindowNumbers: Set<Int>,
        outputURL: URL
    ) async throws {
        guard !isRecording else { throw RecordingServiceError.alreadyRecording }

        if !permissions.hasScreenRecordingPermission {
            _ = permissions.requestScreenRecordingPermission()
            throw RecordingServiceError.screenRecordingPermissionRequired
        }

        captureMic = audioConfig.captureMicrophone
        if captureMic {
            let granted = await requestMicrophoneAccess()
            if !granted {
                throw RecordingServiceError.microphonePermissionDenied
            }
        }

        let layout = RecordingGeometry.layout(
            selectionRect: selectionRect,
            displaySize: screen.frame.size,
            backingScaleFactor: screen.backingScaleFactor
        )
        pixelWidth = layout.pixelSize.width
        pixelHeight = layout.pixelSize.height

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) ?? content.displays.first else {
            throw RecordingServiceError.noDisplay
        }

        let excludedWindows = content.windows.filter { excludedWindowNumbers.contains(Int($0.windowID)) }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)

        let config = SCStreamConfiguration()
        config.width = pixelWidth
        config.height = pixelHeight
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(15, min(audioConfig.framesPerSecond, 60))))
        config.showsCursor = audioConfig.showCursor
        config.sourceRect = CGRect(
            x: layout.sourceRect.x,
            y: layout.sourceRect.y,
            width: layout.sourceRect.width,
            height: layout.sourceRect.height
        )
        config.pixelFormat = kCVPixelFormatType_32BGRA

        audioNeedsMix = audioConfig.captureSystemAudio && captureMic
        if audioConfig.captureSystemAudio {
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.channelCount = 2
        }

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: pixelWidth,
            AVVideoHeightKey: pixelHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(2_000_000, pixelWidth * pixelHeight * 4),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(vInput) else { throw RecordingServiceError.writerFailed("video input") }
        writer.add(vInput)

        var aInput: AVAssetWriterInput?
        if audioConfig.captureSystemAudio || captureMic {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecordingServiceError.writerFailed("audio input") }
            writer.add(input)
            aInput = input
        }

        guard writer.startWriting() else {
            throw RecordingServiceError.writerFailed(writer.error?.localizedDescription ?? "startWriting")
        }

        let newStream = SCStream(filter: filter, configuration: config, delegate: streamBridge)
        try newStream.addStreamOutput(streamBridge, type: .screen, sampleHandlerQueue: .global(qos: .userInitiated))
        if audioConfig.captureSystemAudio {
            try newStream.addStreamOutput(streamBridge, type: .audio, sampleHandlerQueue: .global(qos: .userInitiated))
        }
        try await newStream.startCapture()

        if captureMic {
            try startMicrophoneCapture()
        }

        self.assetWriter = writer
        self.videoInput = vInput
        self.audioInput = aInput
        self.outputURL = outputURL
        self.stream = newStream
        self.isRecording = true
        self.isPausedInternal = false
        self.sessionStarted = false
        self.sessionClock.start(at: ProcessInfo.processInfo.systemUptime)
        self.lastVideoPTS = .zero
    }

    fileprivate func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer, type: SCStreamOutputType) {
        guard isRecording, !isPausedInternal, let writer = assetWriter else { return }
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        let offsetSeconds = sessionClock.mediaTimestampOffset(at: ProcessInfo.processInfo.systemUptime)
        guard let timedBuffer = retimeSampleBuffer(sampleBuffer, offsetSeconds: offsetSeconds) else { return }

        if !sessionStarted {
            let pts = CMSampleBufferGetPresentationTimeStamp(timedBuffer)
            writer.startSession(atSourceTime: pts)
            sessionStarted = true
        }

        switch type {
        case .screen:
            guard let videoInput, videoInput.isReadyForMoreMediaData else { return }
            lastVideoPTS = CMSampleBufferGetPresentationTimeStamp(timedBuffer)
            _ = videoInput.append(timedBuffer)
        case .audio:
            guard audioInput != nil else { return }
            if audioNeedsMix {
                pendingSystemAudio = timedBuffer
                tryFlushMixedAudio()
            } else {
                appendAudio(timedBuffer)
            }
        case .microphone:
            break
        @unknown default:
            break
        }
    }

    private func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let audioInput, audioInput.isReadyForMoreMediaData else { return }
        _ = audioInput.append(sampleBuffer)
    }

    private func tryFlushMixedAudio() {
        // When mixing, mic samples drive the mix cadence via handleMicSample.
        _ = pendingSystemAudio
    }

    private func handleMicSample(_ sampleBuffer: CMSampleBuffer) {
        guard isRecording, !isPausedInternal else { return }
        let offsetSeconds = sessionClock.mediaTimestampOffset(at: ProcessInfo.processInfo.systemUptime)
        guard var micBuffer = retimeSampleBuffer(sampleBuffer, offsetSeconds: offsetSeconds) else { return }

        if audioNeedsMix, let system = pendingSystemAudio,
           let mixed = mixAudioBuffers(system: system, mic: micBuffer) {
            micBuffer = mixed
            pendingSystemAudio = nil
        }
        appendAudio(micBuffer)
    }

    private func mixAudioBuffers(system: CMSampleBuffer, mic: CMSampleBuffer) -> CMSampleBuffer? {
        guard let sysData = extractStereoFloat(from: system),
              let micData = extractStereoFloat(from: mic) else {
            return system
        }
        let mixed = AudioSampleMixer.mixStereo(
            leftA: sysData.left, rightA: sysData.right,
            leftB: micData.left, rightB: micData.right
        )
        return createStereoSampleBuffer(left: mixed.left, right: mixed.right, format: sysData.format, pts: CMSampleBufferGetPresentationTimeStamp(system))
    }

    private struct StereoFloat {
        var left: [Float]
        var right: [Float]
        var format: CMFormatDescription
    }

    private func extractStereoFloat(from sampleBuffer: CMSampleBuffer) -> StereoFloat? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer) == noErr,
              let dataPointer else { return nil }
        let count = length / MemoryLayout<Float>.size / 2
        guard count > 0 else { return nil }
        let floats = dataPointer.withMemoryRebound(to: Float.self, capacity: count * 2) { ptr in
            Array(UnsafeBufferPointer(start: ptr, count: count * 2))
        }
        var left = [Float]()
        var right = [Float]()
        left.reserveCapacity(count)
        right.reserveCapacity(count)
        for i in 0..<count {
            left.append(floats[i * 2])
            right.append(floats[i * 2 + 1])
        }
        return StereoFloat(left: left, right: right, format: formatDesc)
    }

    private func createStereoSampleBuffer(left: [Float], right: [Float], format: CMFormatDescription, pts: CMTime) -> CMSampleBuffer? {
        let frames = min(left.count, right.count)
        guard frames > 0 else { return nil }
        var interleaved = [Float]()
        interleaved.reserveCapacity(frames * 2)
        for i in 0..<frames {
            interleaved.append(left[i])
            interleaved.append(right[i])
        }
        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        let byteCount = interleaved.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &block
        ) == noErr, let block else { return nil }
        let copyStatus = interleaved.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard copyStatus == noErr else { return nil }
        let status = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: format,
            sampleCount: CMItemCount(frames),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr else { return nil }
        return sampleBuffer
    }

    private func retimeSampleBuffer(_ sampleBuffer: CMSampleBuffer, offsetSeconds: TimeInterval) -> CMSampleBuffer? {
        guard offsetSeconds > 0 else { return sampleBuffer }
        var timingCount: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &timingCount) == noErr,
              timingCount > 0 else { return sampleBuffer }
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: Int(timingCount))
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: timingCount, arrayToFill: &timing, entriesNeededOut: &timingCount) == noErr else {
            return sampleBuffer
        }
        let offset = CMTime(seconds: offsetSeconds, preferredTimescale: 600)
        for i in 0..<Int(timingCount) {
            timing[i].presentationTimeStamp = CMTimeAdd(timing[i].presentationTimeStamp, offset)
            if timing[i].decodeTimeStamp.isValid {
                timing[i].decodeTimeStamp = CMTimeAdd(timing[i].decodeTimeStamp, offset)
            }
        }
        var newBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer, sampleTimingEntryCount: timingCount, sampleTimingArray: &timing, sampleBufferOut: &newBuffer) == noErr else {
            return sampleBuffer
        }
        return newBuffer
    }

    public func pause() async {
        guard isRecording, !isPausedInternal else { return }
        isPausedInternal = true
        sessionClock.pause(at: ProcessInfo.processInfo.systemUptime)
        try? await stream?.stopCapture()
    }

    public func resume() async {
        guard isRecording, isPausedInternal, let stream else { return }
        sessionClock.resume(at: ProcessInfo.processInfo.systemUptime)
        isPausedInternal = false
        try? await stream.startCapture()
    }

    public func stop() async throws -> RecordingResult {
        guard isRecording, let writer = assetWriter, let url = outputURL else {
            throw RecordingServiceError.notRecording
        }
        let duration = sessionClock.elapsed(at: ProcessInfo.processInfo.systemUptime)
        await teardownStream()

        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        let writerBox = UncheckedSendableAVAssetWriter(writer: writer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writerBox.writer.finishWriting {
                cont.resume()
            }
        }

        if writer.status == .failed {
            throw RecordingServiceError.writerFailed(writer.error?.localizedDescription ?? "finish")
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        resetState()
        return RecordingResult(
            fileURL: url,
            duration: duration,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            fileSizeBytes: size
        )
    }

    public func cancel() async {
        guard isRecording else { return }
        let url = outputURL
        await teardownStream()
        assetWriter?.cancelWriting()
        resetState()
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private func teardownStream() async {
        micSession?.stopRunning()
        micSession = nil
        micOutput = nil
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil
        isRecording = false
        isPausedInternal = false
    }

    private func resetState() {
        assetWriter = nil
        videoInput = nil
        audioInput = nil
        outputURL = nil
        sessionStarted = false
        pendingSystemAudio = nil
    }

    private func startMicrophoneCapture() throws {
        let session = AVCaptureSession()
        session.beginConfiguration()
        guard let device = AVCaptureDevice.default(for: .audio) else { return }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(MicSampleDelegate { [weak self] sample in
            Task { @MainActor in self?.handleMicSample(sample) }
        }, queue: micQueue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        micSession = session
        micOutput = output
    }

    private func requestMicrophoneAccess() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    cont.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }
}

private final class MicSampleDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let handler: (CMSampleBuffer) -> Void
    init(handler: @escaping (CMSampleBuffer) -> Void) {
        self.handler = handler
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        handler(sampleBuffer)
    }
}