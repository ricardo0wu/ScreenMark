import CoreGraphics
import Foundation
import ScreenMarkCore
import Vision

public struct OCRRecognitionResult: Equatable, Sendable {
    public let text: String
    public let lineCount: Int
    public let characterCount: Int

    public init(text: String, lineCount: Int, characterCount: Int) {
        self.text = text
        self.lineCount = lineCount
        self.characterCount = characterCount
    }
}

/// Normalized-coordinate OCR observation (Vision bottom-left origin: `0...1`) decoupled from Vision
/// so multi-line, multi-column, and mixed CJK/Latin line-merging can be deterministically unit-tested.
public struct OCRTextBlock: Equatable, Sendable {
    public let text: String
    public let boundingBox: Rect2D

    public init(text: String, boundingBox: Rect2D) {
        self.text = text
        self.boundingBox = boundingBox
    }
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
            let blocks: [OCRTextBlock] = observations.compactMap { obs in
                guard let candidate = obs.topCandidates(1).first?.string else { return nil }
                return OCRTextBlock(text: candidate, boundingBox: Rect2D(obs.boundingBox))
            }
            guard let result = assembleText(from: blocks) else {
                throw OCRServiceError.noTextFound
            }
            return result
        }.value
    }

    /// Groups normalized OCR bounding boxes into top-to-bottom visual lines (higher `midY` first),
    /// ordering segments left-to-right within each line and preserving natural spacing for CJK vs Latin/columns.
    public static func assembleText(from rawBlocks: [OCRTextBlock]) -> OCRRecognitionResult? {
        let blocks = rawBlocks.compactMap { block -> OCRTextBlock? in
            let trimmed = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return OCRTextBlock(text: trimmed, boundingBox: block.boundingBox)
        }
        guard !blocks.isEmpty else { return nil }

        // Sort top-to-bottom first by descending midY, breaking ties left-to-right
        let ySorted = blocks.sorted { a, b in
            if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.0001 {
                return a.boundingBox.midY > b.boundingBox.midY
            }
            return a.boundingBox.minX < b.boundingBox.minX
        }

        // Cluster into visual lines using vertical overlap/midY proximity
        var lineGroups: [[OCRTextBlock]] = []
        var groupMidYs: [Double] = []
        var groupHeights: [Double] = []

        for block in ySorted {
            let midY = block.boundingBox.midY
            let h = max(0.001, block.boundingBox.height)

            if let lastIdx = lineGroups.indices.last {
                let threshold = max(groupHeights[lastIdx], h) * 0.5
                if abs(midY - groupMidYs[lastIdx]) <= threshold {
                    lineGroups[lastIdx].append(block)
                    let count = Double(lineGroups[lastIdx].count)
                    groupMidYs[lastIdx] = (groupMidYs[lastIdx] * (count - 1.0) + midY) / count
                    groupHeights[lastIdx] = max(groupHeights[lastIdx], h)
                    continue
                }
            }
            lineGroups.append([block])
            groupMidYs.append(midY)
            groupHeights.append(h)
        }

        let lines: [String] = lineGroups.map { group in
            let ordered = group.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            var lineText = ""
            var previousBlock: OCRTextBlock? = nil

            for part in ordered {
                if let prev = previousBlock {
                    let gap = part.boundingBox.minX - prev.boundingBox.maxX
                    let lineHeight = max(prev.boundingBox.height, part.boundingBox.height)
                    let shouldOmitSpace =
                        gap <= lineHeight * 0.6 &&
                        endsWithCJK(prev.text) &&
                        startsWithCJK(part.text)
                    if !shouldOmitSpace {
                        lineText.append(" ")
                    }
                }
                lineText.append(part.text)
                previousBlock = part
            }
            return lineText
        }

        let fullText = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullText.isEmpty else { return nil }
        return OCRRecognitionResult(
            text: fullText,
            lineCount: lines.count,
            characterCount: fullText.count
        )
    }

    private static func isCJKScalar(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, // CJK Unified Ideographs
             0x3400...0x4DBF, // CJK Extension A
             0x3000...0x303F, // CJK Symbols & Punctuation
             0xFF00...0xFFEF: // Fullwidth Forms
            return true
        default:
            return false
        }
    }

    private static func startsWithCJK(_ string: String) -> Bool {
        guard let first = string.unicodeScalars.first else { return false }
        return isCJKScalar(first)
    }

    private static func endsWithCJK(_ string: String) -> Bool {
        guard let last = string.unicodeScalars.last else { return false }
        return isCJKScalar(last)
    }
}
