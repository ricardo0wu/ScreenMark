import Foundation

public struct ClotheslineItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let createdAt: Date
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let displayName: String

    public init(
        id: UUID,
        fileURL: URL,
        createdAt: Date,
        pixelWidth: Int,
        pixelHeight: Int,
        displayName: String
    ) {
        self.id = id
        self.fileURL = fileURL
        self.createdAt = createdAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.displayName = displayName
    }
}