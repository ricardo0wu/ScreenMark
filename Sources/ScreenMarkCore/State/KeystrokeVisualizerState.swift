import Foundation

public struct KeystrokeDisplayEntry: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var label: String
    public var createdAt: TimeInterval

    public init(id: UUID = UUID(), label: String, createdAt: TimeInterval) {
        self.id = id
        self.label = label
        self.createdAt = createdAt
    }

    public func isExpired(at now: TimeInterval, fadeAfter: TimeInterval = 2.0) -> Bool {
        (now - createdAt) >= fadeAfter
    }

    public func opacity(at now: TimeInterval, fadeAfter: TimeInterval = 2.0) -> Double {
        let elapsed = now - createdAt
        if elapsed >= fadeAfter { return 0 }
        let fadeStart = max(0, fadeAfter - 0.45)
        if elapsed <= fadeStart { return 1.0 }
        return max(0, (fadeAfter - elapsed) / (fadeAfter - fadeStart))
    }
}

/// Bottom-center HUD showing recent modifier+key combos during presentation mode.
public struct KeystrokeVisualizerState: Sendable, Equatable {
    public var entries: [KeystrokeDisplayEntry]
    public var maxEntries: Int

    public init(entries: [KeystrokeDisplayEntry] = [], maxEntries: Int = 4) {
        self.entries = entries
        self.maxEntries = max(1, maxEntries)
    }

    public mutating func push(label: String, at now: TimeInterval) {
        entries.append(KeystrokeDisplayEntry(label: label, createdAt: now))
        prune(at: now)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    public mutating func prune(at now: TimeInterval, fadeAfter: TimeInterval = 2.0) {
        entries.removeAll { $0.isExpired(at: now, fadeAfter: fadeAfter) }
    }

    public func visibleEntries(at now: TimeInterval, fadeAfter: TimeInterval = 2.0) -> [KeystrokeDisplayEntry] {
        entries.filter { !$0.isExpired(at: now, fadeAfter: fadeAfter) }
    }
}