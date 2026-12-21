import Foundation

public enum ClotheslineMediaKind: String, Codable, Equatable, Sendable {
    case image
    case video
}

public struct ClotheslineItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let createdAt: Date
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let displayName: String
    public let mediaKind: ClotheslineMediaKind
    public let durationSeconds: Double?

    public init(
        id: UUID,
        fileURL: URL,
        createdAt: Date,
        pixelWidth: Int,
        pixelHeight: Int,
        displayName: String,
        mediaKind: ClotheslineMediaKind = .image,
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.fileURL = fileURL
        self.createdAt = createdAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.displayName = displayName
        self.mediaKind = mediaKind
        self.durationSeconds = durationSeconds
    }

    enum CodingKeys: String, CodingKey {
        case id, fileURL, createdAt, pixelWidth, pixelHeight, displayName, mediaKind, durationSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        fileURL = try container.decode(URL.self, forKey: .fileURL)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        pixelWidth = try container.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try container.decode(Int.self, forKey: .pixelHeight)
        displayName = try container.decode(String.self, forKey: .displayName)
        mediaKind = (try? container.decodeIfPresent(ClotheslineMediaKind.self, forKey: .mediaKind)) ?? .image
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
    }
}