import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing

@Suite("Region recording AVAssetWriter")
struct RecordingWriterTests {
    @Test("Pixel-buffer adaptor writes an MP4 with a non-zero video track duration")
    func pixelBufferAdaptorRoundTrip() async throws {
        let width = 64
        let height = 64
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sm-writer-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true
        #expect(writer.canAdd(input))
        writer.add(input)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var pixelBuffer: CVPixelBuffer?
        let createStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        #expect(createStatus == kCVReturnSuccess)
        guard let pixelBuffer else {
            Issue.record("Expected CVPixelBuffer")
            return
        }

        for frameIndex in 0..<15 {
            let pts = CMTime(seconds: Double(frameIndex) / 30.0, preferredTimescale: 600)
            var spins = 0
            while !input.isReadyForMoreMediaData, spins < 500 {
                spins += 1
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            #expect(input.isReadyForMoreMediaData)
            #expect(adaptor.append(pixelBuffer, withPresentationTime: pts))
        }

        input.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        #expect(writer.status == .completed)

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
        let track = tracks[0]
        let naturalSize = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration)
        #expect(naturalSize.width == CGFloat(width))
        #expect(naturalSize.height == CGFloat(height))
        #expect(CMTimeGetSeconds(duration) > 0.1)
    }
}