import Foundation

public struct LaserTrailPoint: Equatable, Sendable {
    public var location: Point2D
    public var timestamp: TimeInterval

    public init(location: Point2D, timestamp: TimeInterval) {
        self.location = location
        self.timestamp = timestamp
    }
}

/// Smooth fading laser pointer trail sampled at ~60fps while the laser tool is active.
public struct LaserTrailState: Sendable, Equatable {
    public var points: [LaserTrailPoint]
    public var maxAge: TimeInterval
    public var minSampleDistance: Double

    public init(
        points: [LaserTrailPoint] = [],
        maxAge: TimeInterval = 0.85,
        minSampleDistance: Double = 3.0
    ) {
        self.points = points
        self.maxAge = maxAge
        self.minSampleDistance = minSampleDistance
    }

    public mutating func append(location: Point2D, at now: TimeInterval) {
        if let last = points.last,
           last.location.distance(to: location) < minSampleDistance {
            return
        }
        points.append(LaserTrailPoint(location: location, timestamp: now))
        prune(olderThan: now - maxAge)
    }

    public mutating func prune(olderThan cutoff: TimeInterval) {
        points.removeAll { $0.timestamp < cutoff }
    }

    public func visiblePoints(at now: TimeInterval) -> [LaserTrailPoint] {
        points.filter { (now - $0.timestamp) <= maxAge }
    }
}