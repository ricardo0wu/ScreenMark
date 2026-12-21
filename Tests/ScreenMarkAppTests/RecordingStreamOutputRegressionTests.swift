import Foundation
import Testing
@testable import ScreenMarkAppKit

@Suite("SCStreamOutput registration contract")
struct RecordingStreamOutputRegressionTests {
    @Test("Probe output exposes the ScreenCaptureKit sample-buffer Objective-C selector")
    func sampleBufferSelectorIsExposed() {
        let probe = RecordingStreamOutputConformanceProbe()
        let selector = RecordingStreamOutputConformance.didOutputSampleBufferSelector
        #expect(probe.responds(to: selector))
        #expect(probe.isKind(of: NSObject.self))
    }

    @Test("SCStream retains outputs only when the caller holds a strong reference")
    func strongRetentionRequiredForStreamOutput() {
        weak var weakProbe: RecordingStreamOutputConformanceProbe?
        autoreleasepool {
            let probe = RecordingStreamOutputConformanceProbe()
            weakProbe = probe
            #expect(weakProbe != nil)
        }
        #expect(weakProbe == nil)
    }
}