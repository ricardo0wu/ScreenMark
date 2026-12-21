import AppKit
import AVFoundation
import CoreFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
@preconcurrency import ScreenCaptureKit
import ScreenMarkCore

private let recordingLogger = Logger(subsystem: "com.screenmark.app", category: "ScreenRecording")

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
    case noFramesCaptured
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
        case .noFramesCaptured:
            return L10n.string("error.recording.no_frames_captured")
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
    func updateRegion(_ newRectInDisplayPoints: Rect2D, isFinal: Bool) async throws
    func stop() async throws -> RecordingResult
    func cancel() async
}

// MARK: - Media processor (serial writer queue)

private struct UncheckedSendableAVAssetWriter: @unchecked Sendable {
    let writer: AVAssetWriter
}

private struct UncheckedSendableSampleBuffer: @unchecked Sendable {
    let buffer: CMSampleBuffer
}

private struct ScreenRecordingTarget: Sendable {
    let displayID: CGDirectDisplayID
    let frameSize: CGSize
    let backingScaleFactor: CGFloat
}

private final class RecordingMediaProcessor: @unchecked Sendable {
    private let writerQueue = DispatchQueue(label: "com.screenmark.recording.writer")
    /// Strong reference required for the lifetime of `SCStream` capture (`addStreamOutput` does not retain the output).
    private var streamBridge: RecordingStreamBridge?

    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInput: AVAssetWriterInput?
    private var outputURL: URL?
    private var pixelWidth = 0
    private var pixelHeight = 0
    private var stream: SCStream?
    private var micSession: AVCaptureSession?
    private var sessionClock = RecordingSessionClock()
    private var timeline = RecordingMonotonicTimeline()
    private var isPaused = false
    private var isActive = false
    private var audioNeedsMix = false
    private var captureSystemAudio = false
    private var captureMic = false
    private var systemPCMRing = RecordingStereoPCMRingBuffer(capacity: 8)
    private var mixedAudioFormat: CMFormatDescription?
    private var sessionStartPTS: CMTime?
    private var loggedFirstVideoFrame = false
    private var activeTarget: ScreenRecordingTarget?
    private var activeAudioConfig: RecordingAudioConfig?
    private var activeSelectionRect: Rect2D?
    private var configUpdateInFlight = false
    private var pendingSelectionRect: Rect2D?
    private var pendingRegionUpdateIsFinal = false
    private var lastRegionStreamConfigUpdateUptime: TimeInterval = 0
    private static let regionStreamConfigMinInterval: TimeInterval = 0.033

    func processStreamSample(_ buffer: CMSampleBuffer, type: SCStreamOutputType) {
        handleStreamSample(buffer, type: type)
    }

    func processMicSample(_ buffer: CMSampleBuffer) {
        handleMicSample(buffer)
    }

    func setPaused(_ paused: Bool) {
        writerQueue.async { [weak self] in
            guard let self, self.isActive else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if paused {
                self.isPaused = true
                self.sessionClock.pause(at: now)
            } else {
                self.sessionClock.resume(at: now)
                self.isPaused = false
            }
        }
    }

    var paused: Bool {
        writerQueue.sync { isPaused }
    }

    var active: Bool {
        writerQueue.sync { isActive }
    }

    func start(
        shareable: SCShareableContent,
        target: ScreenRecordingTarget,
        selectionRect: Rect2D,
        audioConfig: RecordingAudioConfig,
        excludedWindowNumbers: Set<Int>,
        outputURL: URL
    ) async throws {
        let preparedStream: SCStream = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SCStream, Error>) in
            writerQueue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: RecordingServiceError.notRecording)
                    return
                }
                do {
                    let stream = try self.prepareRecording(
                        shareable: shareable,
                        target: target,
                        selectionRect: selectionRect,
                        audioConfig: audioConfig,
                        excludedWindowNumbers: excludedWindowNumbers,
                        outputURL: outputURL
                    )
                    cont.resume(returning: stream)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        do {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                writerQueue.async { [weak self] in
                    guard let self else {
                        cont.resume()
                        return
                    }
                    self.stream = preparedStream
                    self.isActive = true
                    self.isPaused = false
                    self.sessionClock.start(at: ProcessInfo.processInfo.systemUptime)
                    cont.resume()
                }
            }
            recordingLogger.info("SCStream startCapture() beginning")
            try await preparedStream.startCapture()
            recordingLogger.info("SCStream startCapture() succeeded")
        } catch {
            await rollbackFailedStartCapture(preparedStream: preparedStream)
            throw error
        }
    }

    private func rollbackFailedStartCapture(preparedStream: SCStream) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writerQueue.async { [weak self] in
                guard let self else {
                    cont.resume()
                    return
                }
                Task {
                    await self.tearDownPreparedRecording(preparedStream: preparedStream)
                    cont.resume()
                }
            }
        }
    }

    /// Reverses `prepareRecording` when `SCStream.startCapture()` fails after writer/mic setup.
    private func tearDownPreparedRecording(preparedStream: SCStream) async {
        micSession?.stopRunning()
        micSession = nil
        streamBridge = nil
        try? await preparedStream.stopCapture()
        let url = outputURL
        assetWriter?.cancelWriting()
        resetState()
        isActive = false
        isPaused = false
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func stop() async throws -> RecordingResult {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<RecordingResult, Error>) in
            writerQueue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: RecordingServiceError.notRecording)
                    return
                }
                Task {
                    do {
                        let result = try await self.finishWriting()
                        cont.resume(returning: result)
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        }
    }

    func cancel() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writerQueue.async { [weak self] in
                guard let self else { cont.resume(); return }
                Task {
                    await self.abortWriting(deleteFile: true)
                    cont.resume()
                }
            }
        }
    }

    private func prepareRecording(
        shareable content: SCShareableContent,
        target: ScreenRecordingTarget,
        selectionRect: Rect2D,
        audioConfig: RecordingAudioConfig,
        excludedWindowNumbers: Set<Int>,
        outputURL: URL
    ) throws -> SCStream {
        guard !isActive else { throw RecordingServiceError.alreadyRecording }

        captureMic = audioConfig.captureMicrophone
        captureSystemAudio = audioConfig.captureSystemAudio
        audioNeedsMix = captureSystemAudio && captureMic

        let layout = RecordingGeometry.layout(
            selectionRect: selectionRect,
            displaySize: target.frameSize,
            backingScaleFactor: Double(target.backingScaleFactor)
        )
        pixelWidth = layout.pixelSize.width
        pixelHeight = layout.pixelSize.height

        guard let display = content.displays.first(where: { $0.displayID == target.displayID }) ?? content.displays.first else {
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
        config.queueDepth = 5
        if captureSystemAudio {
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
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: pixelWidth,
                kCVPixelBufferHeightKey as String: pixelHeight
            ]
        )

        var aInput: AVAssetWriterInput?
        if captureSystemAudio || captureMic {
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
            mixedAudioFormat = Self.makeMixedPCMFormatDescription()
        }

        guard writer.startWriting() else {
            throw RecordingServiceError.writerFailed(writer.error?.localizedDescription ?? "startWriting")
        }

        let bridge = RecordingStreamBridge(processor: self)
        streamBridge = bridge
        let newStream = SCStream(filter: filter, configuration: config, delegate: bridge)
        try newStream.addStreamOutput(bridge, type: .screen, sampleHandlerQueue: writerQueue)
        recordingLogger.info("SCStream registered screen output (bridge=\(ObjectIdentifier(bridge).hashValue, privacy: .public))")
        if captureSystemAudio {
            try newStream.addStreamOutput(bridge, type: .audio, sampleHandlerQueue: writerQueue)
            recordingLogger.info("SCStream registered audio output")
        }

        if captureMic {
            try startMicrophoneCapture()
        }

        assetWriter = writer
        videoInput = vInput
        pixelBufferAdaptor = adaptor
        audioInput = aInput
        self.outputURL = outputURL
        timeline.reset()
        systemPCMRing.clear()
        sessionStartPTS = nil
        activeTarget = target
        activeAudioConfig = audioConfig
        activeSelectionRect = selectionRect
        return newStream
    }

    func updateRegion(selectionRect: Rect2D, isFinal: Bool = false) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            writerQueue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: RecordingServiceError.notRecording)
                    return
                }
                guard self.isActive, self.stream != nil,
                      self.activeTarget != nil, self.activeAudioConfig != nil else {
                    cont.resume(throwing: RecordingServiceError.notRecording)
                    return
                }
                self.pendingSelectionRect = selectionRect
                if isFinal {
                    self.pendingRegionUpdateIsFinal = true
                }
                let shouldStartDrain = !self.configUpdateInFlight
                if shouldStartDrain {
                    self.configUpdateInFlight = true
                    Task { [weak self] in
                        await self?.runPendingRegionUpdateDrain()
                    }
                }
                cont.resume()
            }
        }
    }

    private func runPendingRegionUpdateDrain() async {
        while true {
            var rect: Rect2D?
            var isFinal = false
            writerQueue.sync { [weak self] in
                guard let self else { return }
                rect = self.pendingSelectionRect
                self.pendingSelectionRect = nil
                isFinal = self.pendingRegionUpdateIsFinal
                self.pendingRegionUpdateIsFinal = false
            }
            guard var applyRect = rect else {
                writerQueue.async { [weak self] in
                    self?.configUpdateInFlight = false
                }
                return
            }

            if !isFinal, lastRegionStreamConfigUpdateUptime > 0 {
                let elapsed = ProcessInfo.processInfo.systemUptime - lastRegionStreamConfigUpdateUptime
                if elapsed < Self.regionStreamConfigMinInterval {
                    let waitNs = UInt64((Self.regionStreamConfigMinInterval - elapsed) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: waitNs)
                    writerQueue.sync { [weak self] in
                        guard let self else { return }
                        if let newer = self.pendingSelectionRect {
                            applyRect = newer
                            self.pendingSelectionRect = nil
                            isFinal = isFinal || self.pendingRegionUpdateIsFinal
                            self.pendingRegionUpdateIsFinal = false
                        }
                    }
                }
            }

            let work: (SCStream, ScreenRecordingTarget, RecordingAudioConfig)? = writerQueue.sync { [weak self] in
                guard let self, let stream = self.stream,
                      let target = self.activeTarget, let audioConfig = self.activeAudioConfig else {
                    return nil
                }
                return (stream, target, audioConfig)
            }
            guard let (stream, target, audioConfig) = work else {
                writerQueue.async { [weak self] in
                    self?.configUpdateInFlight = false
                }
                return
            }
            let layout = RecordingGeometry.layout(
                selectionRect: applyRect,
                displaySize: target.frameSize,
                backingScaleFactor: Double(target.backingScaleFactor)
            )
            guard layout.pixelSize.width == pixelWidth, layout.pixelSize.height == pixelHeight else {
                recordingLogger.error("updateRegion rejected size change")
                continue
            }
            let config = makeStreamConfiguration(layout: layout, audioConfig: audioConfig)
            do {
                try await stream.updateConfiguration(config)
                let appliedRect = applyRect
                writerQueue.async { [weak self] in
                    self?.activeSelectionRect = appliedRect
                }
                lastRegionStreamConfigUpdateUptime = ProcessInfo.processInfo.systemUptime
                recordingLogger.info("SCStream updateConfiguration applied sourceRect")
            } catch {
                recordingLogger.error("SCStream updateConfiguration failed: \(error.localizedDescription, privacy: .public)")
                writerQueue.async { [weak self] in
                    self?.configUpdateInFlight = false
                }
                return
            }

            let hasMore: Bool = writerQueue.sync { [weak self] in
                guard let self else { return false }
                return self.pendingSelectionRect != nil
            }
            if !hasMore {
                writerQueue.async { [weak self] in
                    self?.configUpdateInFlight = false
                }
                return
            }
        }
    }

    private func makeStreamConfiguration(
        layout: (sourceRect: RecordingSourceRect, pixelSize: RecordingPixelSize),
        audioConfig: RecordingAudioConfig
    ) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = pixelWidth
        config.height = pixelHeight
        config.minimumFrameInterval = CMTime(
            value: 1,
            timescale: CMTimeScale(max(15, min(audioConfig.framesPerSecond, 60)))
        )
        config.showsCursor = audioConfig.showCursor
        config.sourceRect = CGRect(
            x: layout.sourceRect.x,
            y: layout.sourceRect.y,
            width: layout.sourceRect.width,
            height: layout.sourceRect.height
        )
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 5
        if captureSystemAudio {
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.channelCount = 2
        }
        return config
    }

    private func handleStreamSample(_ sampleBuffer: CMSampleBuffer, type: SCStreamOutputType) {
        guard isActive, !isPaused, let writer = assetWriter else { return }
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        let sourcePTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let sourceSeconds = CMTimeGetSeconds(sourcePTS)
        guard sourceSeconds.isFinite else { return }

        switch type {
        case .screen:
            guard Self.isWritableScreenCaptureVideoFrame(sampleBuffer) else { return }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            guard let videoInput, let adaptor = pixelBufferAdaptor else { return }
            guard videoInput.isReadyForMoreMediaData else { return }
            guard let mappedSeconds = timeline.acceptVideo(sourceSeconds) else { return }
            let mappedPTS = CMTime(seconds: mappedSeconds, preferredTimescale: 600)
            if sessionStartPTS == nil {
                writer.startSession(atSourceTime: mappedPTS)
                sessionStartPTS = mappedPTS
            }
            if !loggedFirstVideoFrame {
                loggedFirstVideoFrame = true
                recordingLogger.info("First writable screen frame received")
            }
            if !adaptor.append(pixelBuffer, withPresentationTime: mappedPTS) {
                recordingLogger.error("Pixel buffer append failed: \(writer.error?.localizedDescription ?? "unknown", privacy: .public)")
            }

        case .audio:
            guard captureSystemAudio else { return }
            if audioNeedsMix {
                guard let pcm = extractStereoPCM(from: sampleBuffer) else { return }
                systemPCMRing.push(RecordingStereoPCMRingBuffer.Entry(pcm: pcm, timestampSeconds: sourceSeconds))
            } else {
                guard timeline.hasStartedSession else { return }
                guard let mappedSeconds = timeline.acceptAudio(sourceSeconds) else { return }
                let mappedPTS = CMTime(seconds: mappedSeconds, preferredTimescale: 600)
                guard let retimed = copySampleBuffer(sampleBuffer, presentationTime: mappedPTS) else { return }
                appendAACAudio(retimed)
            }

        default:
            break
        }
    }

    private func handleMicSample(_ sampleBuffer: CMSampleBuffer) {
        guard isActive, !isPaused, captureMic else { return }
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
        let sourcePTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let sourceSeconds = CMTimeGetSeconds(sourcePTS)
        guard sourceSeconds.isFinite else { return }

        if audioNeedsMix {
            guard let micPCM = extractStereoPCM(from: sampleBuffer) else { return }
            if let systemEntry = systemPCMRing.pop() {
                mixAndAppendAudio(system: systemEntry.pcm, mic: micPCM, timestampSeconds: sourceSeconds)
            } else {
                let silence = RecordingStereoPCM(left: [Float](repeating: 0, count: micPCM.frameCount), right: [Float](repeating: 0, count: micPCM.frameCount))
                mixAndAppendAudio(system: silence, mic: micPCM, timestampSeconds: sourceSeconds)
            }
        } else {
            guard timeline.hasStartedSession else { return }
            guard let mappedSeconds = timeline.acceptAudio(sourceSeconds) else { return }
            let mappedPTS = CMTime(seconds: mappedSeconds, preferredTimescale: 600)
            guard let retimed = copySampleBuffer(sampleBuffer, presentationTime: mappedPTS) else { return }
            appendAACAudio(retimed)
        }
    }

    private func mixAndAppendAudio(system: RecordingStereoPCM, mic: RecordingStereoPCM, timestampSeconds: Double) {
        guard timeline.hasStartedSession else { return }
        guard let mappedSeconds = timeline.acceptAudio(timestampSeconds) else { return }
        let mixed = AudioSampleMixer.mixStereo(
            leftA: system.left, rightA: system.right,
            leftB: mic.left, rightB: mic.right
        )
        guard mixed.left.count > 0,
              let format = mixedAudioFormat,
              let pcmBuffer = makePCMSampleBuffer(left: mixed.left, right: mixed.right, format: format, pts: CMTime(seconds: mappedSeconds, preferredTimescale: 600)) else {
            return
        }
        appendAACAudio(pcmBuffer)
    }

    private func appendAACAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let audioInput, audioInput.isReadyForMoreMediaData else { return }
        _ = audioInput.append(sampleBuffer)
    }

    private func finishWriting() async throws -> RecordingResult {
        guard isActive, let writer = assetWriter, let url = outputURL else {
            throw RecordingServiceError.notRecording
        }
        let duration = sessionClock.elapsed(at: ProcessInfo.processInfo.systemUptime)
        await teardownCapture()

        guard timeline.hasStartedSession else {
            recordingLogger.error("No video frames written before stop (writer status \(String(describing: writer.status), privacy: .public))")
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            resetState()
            throw RecordingServiceError.noFramesCaptured
        }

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
        let result = RecordingResult(
            fileURL: url,
            duration: duration,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            fileSizeBytes: size
        )
        resetState()
        return result
    }

    private func abortWriting(deleteFile: Bool) async {
        let url = outputURL
        await teardownCapture()
        assetWriter?.cancelWriting()
        if deleteFile, let url { try? FileManager.default.removeItem(at: url) }
        resetState()
    }

    private func teardownCapture() async {
        micSession?.stopRunning()
        micSession = nil
        let activeStream = stream
        stream = nil
        streamBridge = nil
        isActive = false
        isPaused = false
        if let activeStream {
            try? await activeStream.stopCapture()
        }
    }

    private static func isWritableScreenCaptureVideoFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[AnyHashable: Any]],
              let attachment = attachments.first else {
            return CMSampleBufferGetImageBuffer(sampleBuffer) != nil
        }
        let statusKey = SCStreamFrameInfo.status
        let raw = RecordingScreenCaptureFrameGate.statusRawValue(from: attachment, statusKey: statusKey)
        if raw == nil, attachment[statusKey] != nil {
            recordingLogger.debug("Unrecognized SCStreamFrameInfo.status attachment type")
        }
        guard RecordingScreenCaptureFrameGate.isCompleteFrame(statusRaw: raw) else { return false }
        return CMSampleBufferGetImageBuffer(sampleBuffer) != nil
    }

    private func resetState() {
        assetWriter = nil
        videoInput = nil
        pixelBufferAdaptor = nil
        audioInput = nil
        outputURL = nil
        sessionStartPTS = nil
        systemPCMRing.clear()
        timeline.reset()
        loggedFirstVideoFrame = false
        activeTarget = nil
        activeAudioConfig = nil
        activeSelectionRect = nil
        pendingSelectionRect = nil
        pendingRegionUpdateIsFinal = false
        lastRegionStreamConfigUpdateUptime = 0
        configUpdateInFlight = false
    }

    private func startMicrophoneCapture() throws {
        let session = AVCaptureSession()
        session.beginConfiguration()
        guard let device = AVCaptureDevice.default(for: .audio) else { return }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false
        ] as [String: Any]
        let processor = self
        output.setSampleBufferDelegate(MicSampleDelegate { sample in
            processor.processMicSample(sample)
        }, queue: writerQueue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        micSession = session
    }

    private func extractStereoPCM(from sampleBuffer: CMSampleBuffer) -> RecordingStereoPCM? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }
        let asbd = asbdPtr.pointee
        let channels = Int(asbd.mChannelsPerFrame)
        let bits = Int(asbd.mBitsPerChannel)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isPlanar = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0

        if let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
            var length = 0
            var pointer: UnsafeMutablePointer<Int8>?
            if CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
               let pointer, length > 0 {
                let data = Data(bytes: pointer, count: length)
                if let decoded = RecordingAudioPCM.decode(
                    data: data,
                    channelCount: channels,
                    bitsPerChannel: bits,
                    isFloat: isFloat,
                    isPlanar: isPlanar
                ) {
                    return decoded
                }
            }
        }

        var bufferListSize = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &bufferListSize,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard bufferListSize > 0 else { return nil }

        let rawPointer = UnsafeMutableRawPointer.allocate(byteCount: bufferListSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPointer.deallocate() }
        let ablPointer = rawPointer.assumingMemoryBound(to: AudioBufferList.self)

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPointer,
            bufferListSize: bufferListSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return nil }
        _ = blockBuffer

        let bufferCount = Int(ablPointer.pointee.mNumberBuffers)
        guard bufferCount > 0 else { return nil }

        if isPlanar, bufferCount >= 2, isFloat, bits == 32 {
            let list = UnsafeMutableAudioBufferListPointer(ablPointer)
            func floats(at index: Int) -> [Float] {
                let buffer = list[index]
                guard let data = buffer.mData else { return [] }
                let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count))
            }
            return RecordingAudioPCM.stereoFromPlanarFloat32(left: floats(at: 0), right: floats(at: 1))
        }

        let first = ablPointer.pointee.mBuffers
        guard let data = first.mData else { return nil }
        let dataCopy = Data(bytes: data, count: Int(first.mDataByteSize))
        return RecordingAudioPCM.decode(
            data: dataCopy,
            channelCount: channels,
            bitsPerChannel: bits,
            isFloat: isFloat,
            isPlanar: false
        )
    }

    private static func makeMixedPCMFormatDescription() -> CMFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        )
        guard status == noErr else { return nil }
        return format
    }

    private func makePCMSampleBuffer(left: [Float], right: [Float], format: CMFormatDescription, pts: CMTime) -> CMSampleBuffer? {
        let frames = min(left.count, right.count)
        guard frames > 0 else { return nil }
        var interleaved = [Float]()
        interleaved.reserveCapacity(frames * 2)
        for i in 0..<frames {
            interleaved.append(left[i])
            interleaved.append(right[i])
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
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
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreate(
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
        ) == noErr else { return nil }
        return sampleBuffer
    }

    private func copySampleBuffer(_ sampleBuffer: CMSampleBuffer, presentationTime: CMTime) -> CMSampleBuffer? {
        var duration = CMSampleBufferGetDuration(sampleBuffer)
        if !duration.isValid || duration.isIndefinite {
            duration = CMTime(value: 1, timescale: 600)
        }
        var timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &copy
        )
        guard status == noErr else {
            recordingLogger.debug("CMSampleBufferCreateCopyWithNewTiming failed: \(status, privacy: .public)")
            return nil
        }
        return copy
    }
}

private final class RecordingStreamBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private weak var processor: RecordingMediaProcessor?

    init(processor: RecordingMediaProcessor) {
        self.processor = processor
        super.init()
    }

    @objc func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of outputType: SCStreamOutputType
    ) {
        processor?.processStreamSample(sampleBuffer, type: outputType)
    }

    @objc func stream(_ stream: SCStream, didStopWithError error: Error) {
        recordingLogger.error("SCStream stopped with error: \(error.localizedDescription, privacy: .public)")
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

@MainActor
public final class ScreenRecordingService: ScreenRecordingServicing {
    private let permissions: any PermissionChecking
    private var processor: RecordingMediaProcessor?

    public private(set) var isRecording = false
    public var isPaused: Bool { processor?.paused ?? false }

    public init(permissions: any PermissionChecking) {
        self.permissions = permissions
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

        if audioConfig.captureMicrophone {
            let granted = await requestMicrophoneAccess()
            if !granted {
                throw RecordingServiceError.microphonePermissionDenied
            }
        }

        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let target = ScreenRecordingTarget(
            displayID: screen.displayID,
            frameSize: screen.frame.size,
            backingScaleFactor: screen.backingScaleFactor
        )
        let media = RecordingMediaProcessor()
        try await media.start(
            shareable: shareable,
            target: target,
            selectionRect: selectionRect,
            audioConfig: audioConfig,
            excludedWindowNumbers: excludedWindowNumbers,
            outputURL: outputURL
        )
        processor = media
        isRecording = true
    }

    public func pause() async {
        processor?.setPaused(true)
    }

    public func resume() async {
        processor?.setPaused(false)
    }

    public func updateRegion(_ newRectInDisplayPoints: Rect2D, isFinal: Bool = false) async throws {
        guard let processor, isRecording else { throw RecordingServiceError.notRecording }
        try await processor.updateRegion(selectionRect: newRectInDisplayPoints, isFinal: isFinal)
    }

    public func stop() async throws -> RecordingResult {
        guard let processor else { throw RecordingServiceError.notRecording }
        defer {
            self.processor = nil
            isRecording = false
        }
        return try await processor.stop()
    }

    public func cancel() async {
        await processor?.cancel()
        processor = nil
        isRecording = false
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