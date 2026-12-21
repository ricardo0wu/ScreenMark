import Foundation

public protocol FileTrashing: Sendable {
    func trashItem(at url: URL) throws
}

public struct SystemFileTrasher: FileTrashing, Sendable {
    public init() {}

    public func trashItem(at url: URL) throws {
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
    }
}