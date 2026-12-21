import Foundation
@preconcurrency import ScreenCaptureKit

/// Shared selector / retention contract for `SCStream.addStreamOutput` (used by recording and regression tests).
public enum RecordingStreamOutputConformance: Sendable {
    public static var didOutputSampleBufferSelector: Selector {
        #selector(RecordingStreamOutputConformanceProbe.stream(_:didOutputSampleBuffer:of:))
    }
}

@objc
public final class RecordingStreamOutputConformanceProbe: NSObject, SCStreamOutput {
    public var invocationCount = 0

    public override init() {
        super.init()
    }

    @objc public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        invocationCount += 1
    }
}