import Foundation
import ScreenMarkCore
import Testing

@Suite("Region recording core models")
struct RecordingCoreTests {
    @Test("RecordingScreenCaptureFrameGate parses NSNumber status and gates non-complete frames")
    func screenCaptureFrameGate() {
        let key = "status"
        #expect(RecordingScreenCaptureFrameGate.statusRawValue(from: [key: 0], statusKey: key) == 0)
        #expect(RecordingScreenCaptureFrameGate.statusRawValue(from: [key: NSNumber(value: 0)], statusKey: key) == 0)
        #expect(RecordingScreenCaptureFrameGate.statusRawValue(from: [key: "complete"], statusKey: key) == nil)
        #expect(RecordingScreenCaptureFrameGate.isCompleteFrame(statusRaw: 0))
        #expect(!RecordingScreenCaptureFrameGate.isCompleteFrame(statusRaw: 1))
        #expect(RecordingScreenCaptureFrameGate.isCompleteFrame(statusRaw: nil))
    }

    @Test("RecordingGeometry converts AppKit rect to SCK sourceRect and even pixel size")
    func recordingGeometryConversion() {
        let layout = RecordingGeometry.layout(
            selectionRect: Rect2D(x: 100, y: 200, width: 301, height: 151),
            displaySize: CGSize(width: 1440, height: 900),
            backingScaleFactor: 2.0
        )
        #expect(abs(layout.sourceRect.x - 100) < 0.01)
        #expect(abs(layout.sourceRect.y - (900 - 351)) < 0.01)
        #expect(layout.pixelSize.width % 2 == 0)
        #expect(layout.pixelSize.height % 2 == 0)
        #expect(layout.pixelSize.width >= 2)
        #expect(layout.pixelSize.height >= 2)
    }

    @Test("RecordingGeometry.clampedMovedRect locks size and clamps origin")
    func clampedMovedRect() {
        let original = Rect2D(x: 100, y: 80, width: 320, height: 240)
        let moved = RecordingGeometry.clampedMovedRect(
            original: original,
            deltaX: 500,
            deltaY: -200,
            displaySize: CGSize(width: 800, height: 600)
        )
        #expect(moved.width == original.width)
        #expect(moved.height == original.height)
        #expect(moved.x == 480)
        #expect(moved.y == 0)
    }

    @Test("RecordingGeometry clamps out-of-bounds selection")
    func recordingGeometryClamp() {
        let layout = RecordingGeometry.layout(
            selectionRect: Rect2D(x: -50, y: -50, width: 2000, height: 2000),
            displaySize: CGSize(width: 800, height: 600),
            backingScaleFactor: 1.0
        )
        #expect(layout.sourceRect.x >= 0)
        #expect(layout.sourceRect.y >= 0)
        #expect(layout.sourceRect.x + layout.sourceRect.width <= 800)
        #expect(layout.sourceRect.y + layout.sourceRect.height <= 600)
    }

    @Test("RecordingSessionClock tracks pause/resume and media offset")
    func recordingSessionClock() {
        var clock = RecordingSessionClock()
        clock.start(at: 100)
        clock.pause(at: 130)
        #expect(abs(clock.elapsed(at: 140) - 30) < 0.001)
        clock.resume(at: 150)
        #expect(abs(clock.mediaTimestampOffset(at: 160) - 20) < 0.001)
        #expect(abs(clock.elapsed(at: 180) - 60) < 0.001)
    }

    @Test("AudioSampleMixer soft-clips mixed stereo buffers")
    func audioSampleMixer() {
        let a = [Float(0.5), Float(0.2)]
        let b = [Float(0.7), Float(0.9)]
        let mixed = AudioSampleMixer.mixStereo(leftA: a, rightA: a, leftB: b, rightB: b)
        #expect(mixed.left.count == 2)
        #expect(mixed.left.allSatisfy { $0 <= 1.0 && $0 >= -1.0 })
        #expect(mixed.right[1] < 1.2)
    }

    @Test("RecordingOutputNaming is collision-safe")
    func recordingOutputNaming() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let base = RecordingOutputNaming.makeFilename(date: Date(timeIntervalSince1970: 0))
        let first = RecordingOutputNaming.resolveUniqueURL(in: dir, baseFilename: base)
        FileManager.default.createFile(atPath: first.path, contents: Data())
        let second = RecordingOutputNaming.resolveUniqueURL(in: dir, baseFilename: base)
        #expect(first != second)
    }

    @Test("RecordingMonotonicTimeline rejects decreasing PTS and allows pause-gap continuity")
    func monotonicTimelinePauseGap() {
        var timeline = RecordingMonotonicTimeline()
        #expect(timeline.acceptVideo(1.0) == 1.0)
        #expect(timeline.acceptVideo(2.0) == 2.0)
        #expect(timeline.acceptVideo(1.5) == nil)
        // Simulating dropped frames while paused: next accepted frame jumps forward in source time.
        #expect(timeline.acceptVideo(6.0) == 6.0)
        #expect(timeline.acceptAudio(0.5) == nil)
        #expect(timeline.acceptAudio(2.5) == 2.5)
        #expect(timeline.acceptAudio(2.4) == nil)
    }

    @Test("RecordingAudioPCM decodes planar SCK-style and interleaved mic-style PCM with audible mix")
    func pcmDecodeAndMix() {
        let planarLeft: [Float] = [0.25, -0.25, 0.5]
        let planarRight: [Float] = [0.1, 0.2, 0.3]
        let planarBytes = planarLeft + planarRight
        let planarData = planarBytes.withUnsafeBufferPointer { Data(buffer: $0) }
        let system = RecordingAudioPCM.decode(
            data: planarData,
            channelCount: 2,
            bitsPerChannel: 32,
            isFloat: true,
            isPlanar: true
        )
        #expect(system?.peakMagnitude ?? 0 > 0.09)

        let interleaved: [Float] = [0.2, 0.1, 0.4, -0.2, 0.05, 0.15]
        let micData = interleaved.withUnsafeBufferPointer { Data(buffer: $0) }
        let mic = RecordingAudioPCM.decode(
            data: micData,
            channelCount: 2,
            bitsPerChannel: 32,
            isFloat: true,
            isPlanar: false
        )
        guard let system, let mic else {
            Issue.record("Expected PCM decode success")
            return
        }
        let mixed = AudioSampleMixer.mixStereo(
            leftA: system.left, rightA: system.right,
            leftB: mic.left, rightB: mic.right
        )
        #expect(mixed.left.count == 3)
        #expect(mixed.left[0] > 0.35)
        #expect(mixed.left.allSatisfy { abs($0) <= 1.0 })
    }

    @Test("RecordingMonotonicTimeline requires video before audio session")
    func audioBeforeVideoDropped() {
        var timeline = RecordingMonotonicTimeline()
        #expect(timeline.acceptAudio(1.0) == nil)
        #expect(timeline.acceptVideo(2.0) == 2.0)
        #expect(timeline.hasStartedSession)
    }

    @Test("AppSettings decodes without recording keys")
    func appSettingsBackwardCompatibleRecording() throws {
        let legacy = """
        {"schemaVersion":3,"language":"en","launchAtLogin":false,"screenshotDirectoryPath":"~/Desktop"}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacy)
        #expect(decoded.recordingCaptureSystemAudio == true)
        #expect(decoded.recordingCaptureMicrophone == false)
        #expect(decoded.recordingFPS == 30)
        #expect(decoded.recordingDirectoryPath == nil)
        #expect(decoded.recordingAutoCopyToClipboard == true)
    }

    @Test("recordingAutoCopyToClipboard encodes and decodes false")
    func recordingAutoCopyRoundTrip() throws {
        var settings = AppSettings()
        settings.recordingAutoCopyToClipboard = false
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.recordingAutoCopyToClipboard == false)
    }
}