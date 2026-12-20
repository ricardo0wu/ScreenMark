import Foundation

public struct BarcodePayload: Equatable, Sendable {
    public var symbology: String
    public var payload: String

    public init(symbology: String, payload: String) {
        self.symbology = symbology
        self.payload = payload
    }
}

/// Testable parser for Vision barcode observation payloads (mock-friendly).
public enum BarcodePayloadParser {
    public static func parse(observations: [(symbology: String, payload: String?)]) -> [BarcodePayload] {
        observations.compactMap { obs in
            guard let text = obs.payload?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            return BarcodePayload(symbology: obs.symbology, payload: text)
        }
    }

    public static func primaryPayload(from results: [BarcodePayload]) -> BarcodePayload? {
        results.first
    }
}