import Foundation

/// Per-session auto-incrementing counter for numbered callout bubbles (①②③…).
public struct NumberedBubbleCounter: Sendable, Equatable {
    public private(set) var nextNumber: Int = 1

    public init(nextNumber: Int = 1) {
        self.nextNumber = max(1, nextNumber)
    }

    public mutating func takeNext() -> Int {
        defer { nextNumber += 1 }
        return nextNumber
    }

    public mutating func reset() {
        nextNumber = 1
    }

    /// Renders circled digits for 1…20, then plain `(n)` beyond.
    public static func displayLabel(for number: Int) -> String {
        guard number >= 1, number <= 20 else { return "(\(number))" }
        if let scalar = Unicode.Scalar(0x245F + number) {
            return String(Character(scalar))
        }
        return "(\(number))"
    }
}