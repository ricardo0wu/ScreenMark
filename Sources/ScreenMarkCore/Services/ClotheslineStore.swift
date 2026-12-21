import CoreGraphics
import Foundation
import ImageIO

public final class ClotheslineStore: @unchecked Sendable {
    public private(set) var items: [ClotheslineItem] = []

    public let stagingDirectory: URL
    private let fileManager: FileManager
    private let trasher: any FileTrashing

    public static func defaultStagingDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("ScreenMark/Clothesline", isDirectory: true)
    }

    public init(
        stagingDirectory: URL? = nil,
        fileManager: FileManager = .default,
        trasher: any FileTrashing = SystemFileTrasher()
    ) {
        self.fileManager = fileManager
        self.stagingDirectory = stagingDirectory ?? Self.defaultStagingDirectory(fileManager: fileManager)
        self.trasher = trasher
    }

    @discardableResult
    public func loadExistingItems() -> [ClotheslineItem] {
        try? fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        guard let urls = try? fileManager.contentsOfDirectory(
            at: stagingDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            items = []
            return items
        }

        let pngs = urls.filter { $0.pathExtension.lowercased() == "png" }
        let sorted = pngs.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate)
                ?? (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate)
                ?? (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            if lDate != rDate { return lDate < rDate }
            return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
        }

        items = sorted.compactMap { url in
            Self.item(fromExistingFile: url)
        }
        return items
    }

    @discardableResult
    public func addItem(pngData: Data, pixelWidth: Int, pixelHeight: Int, now: Date = Date()) throws -> ClotheslineItem {
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let url = try uniqueHangFileURL(for: now)
        try pngData.write(to: url, options: .atomic)
        let item = ClotheslineItem(
            id: UUID(),
            fileURL: url,
            createdAt: now,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            displayName: url.lastPathComponent
        )
        items.append(item)
        return item
    }

    @discardableResult
    public func removeItem(id: UUID) throws -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let item = items[index]
        if fileManager.fileExists(atPath: item.fileURL.path) {
            try trasher.trashItem(at: item.fileURL)
        }
        items.remove(at: index)
        return true
    }

    @discardableResult
    public func collectAll() throws -> Int {
        let toTrash = items
        var count = 0
        for item in toTrash {
            if fileManager.fileExists(atPath: item.fileURL.path) {
                try trasher.trashItem(at: item.fileURL)
                count += 1
            }
        }
        items.removeAll()
        return count
    }

    // MARK: - Helpers

    private func uniqueHangFileURL(for now: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let baseStamp = formatter.string(from: now)
        let ms = Int((now.timeIntervalSince1970 * 1000).truncatingRemainder(dividingBy: 1000))
        var suffix = ms
        while suffix < 1000 {
            let name = String(format: "ScreenMark_Hang_%@_%03d.png", baseStamp, suffix)
            let url = stagingDirectory.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: url.path) {
                return url
            }
            suffix += 1
        }
        throw NSError(domain: "ClotheslineStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not allocate unique hang filename"])
    }

    private static func item(fromExistingFile url: URL) -> ClotheslineItem? {
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate)
            ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? Date()
        var width = 0
        var height = 0
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int {
            width = w
            height = h
        }
        return ClotheslineItem(
            id: UUID(),
            fileURL: url,
            createdAt: created,
            pixelWidth: width,
            pixelHeight: height,
            displayName: url.lastPathComponent
        )
    }
}