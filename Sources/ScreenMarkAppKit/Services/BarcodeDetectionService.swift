import CoreGraphics
import Foundation
import ScreenMarkCore
import Vision

@MainActor
public enum BarcodeDetectionService {
    public static func detectBarcodes(in image: CGImage) async -> [BarcodePayload] {
        await withCheckedContinuation { continuation in
            let request = VNDetectBarcodesRequest { request, _ in
                let observations = (request.results as? [VNBarcodeObservation]) ?? []
                let pairs = observations.map { obs in
                    (symbology: obs.symbology.rawValue, payload: obs.payloadStringValue)
                }
                continuation.resume(returning: BarcodePayloadParser.parse(observations: pairs))
            }
            request.revision = VNDetectBarcodesRequestRevision3
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(returning: [])
            }
        }
    }
}