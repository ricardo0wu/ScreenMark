import CoreGraphics
import Foundation
import ScreenMarkCore
import Vision

public struct OCRRecognitionResult: Sendable {
    public let text: String
    public let lineCount: Int
    public let characterCount: Int
}

public enum OCRServiceError: LocalizedError {
    case noTextFound
    case recognitionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noTextFound:
            return L10n.string("error.ocr.no_text_found")
        case .recognitionFailed(let detail):
            return L10n.format("error.ocr.recognition_failed", detail)
        }
    }
}

public enum OCRService {
    /// Performs offline macOS Vision OCR (Simplified/Traditional Chinese + English) on a CGImage.
    public static func recognizeText(in cgImage: CGImage) async throws -> OCRRecognitionResult {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                throw OCRServiceError.recognitionFailed(error.localizedDescription)
            }

            let observations = request.results ?? []
            guard !observations.isEmpty else {
                throw OCRServiceError.noTextFound
            }

            // Sort observations top-to-bottom (Vision normalized coords have origin at bottom-left, so higher midY = higher on screen),
            // grouping segments that sit on the same visual line left-to-right.
            let sorted = observations.sorted { a, b in
                let ay = a.boundingBox.midY
                let by = b.boundingBox.midY
                let lineThreshold = max(a.boundingBox.height, b.boundingBox.height) * 0.5
                if abs(ay - by) > lineThreshold {
                    return ay > by
                }
                return a.boundingBox.minX < b.boundingBox.minX
            }

            var lines: [String] = []
            var currentLineParts: [String] = []
            var currentLineMidY: CGFloat?
            var currentLineHeight: CGFloat = 0

            for obs in sorted {
                guard let candidate = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                      !candidate.isEmpty else { continue }
                let midY = obs.boundingBox.midY
                let h = obs.boundingBox.height
                if let refY = currentLineMidY, abs(midY - refY) <= max(currentLineHeight, h) * 0.5 {
                    currentLineParts.append(candidate)
                } else {
                    if !currentLineParts.isEmpty {
                        lines.append(currentLineParts.joined(separator: " "))
                    }
                    currentLineParts = [candidate]
                    currentLineMidY = midY
                    currentLineHeight = h
                }
            }
            if !currentLineParts.isEmpty {
                lines.append(currentLineParts.joined(separator: " "))
            }

            let fullText = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fullText.isEmpty else {
                throw OCRServiceError.noTextFound
            }
            return OCRRecognitionResult(
                text: fullText,
                lineCount: lines.count,
                characterCount: fullText.count
            )
        }.value
    }
}
