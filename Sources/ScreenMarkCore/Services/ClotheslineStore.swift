import CoreGraphics
import Foundation
import ImageIO

public final class ClotheslineStore: @unchecked Sendable {
    public private(set) var items: [ClotheslineItem] = []

    public let stagingDirectory: URL
    private let fileManager: FileManager
    private let trasher: any FileTrashing
    private var orderURL: URL { stagingDirectory.appendingPathComponent(".order.json") }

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

        let media = urls.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "png" || ext == "mp4"
        }
        // IDs are regenerated on launch. Rank only files found on disk, leaving
        // unlisted media in chronological order after the manually sorted items.
        let savedNames = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: orderURL))) ?? []
        let ranks = Dictionary(savedNames.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        let sorted = media.sorted { lhs, rhs in
            let leftRank = ranks[lhs.lastPathComponent] ?? Int.max
            let rightRank = ranks[rhs.lastPathComponent] ?? Int.max
            if leftRank != rightRank { return leftRank < rightRank }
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
        let url = try uniqueHangFileURL(extension: "png", for: now)
        try pngData.write(to: url, options: .atomic)
        let item = ClotheslineItem(
            id: UUID(),
            fileURL: url,
            createdAt: now,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            displayName: url.lastPathComponent,
            mediaKind: .image,
            durationSeconds: nil
        )
        items.append(item)
        refreshSavedOrder()
        return item
    }

    @discardableResult
    public func addVideoItem(
        from sourceURL: URL,
        pixelWidth: Int,
        pixelHeight: Int,
        durationSeconds: Double,
        now: Date = Date()
    ) throws -> ClotheslineItem {
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let destination = try uniqueHangFileURL(extension: "mp4", for: now)
        try moveItemReplacingIfNeeded(from: sourceURL, to: destination)
        let item = ClotheslineItem(
            id: UUID(),
            fileURL: destination,
            createdAt: now,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            displayName: destination.lastPathComponent,
            mediaKind: .video,
            durationSeconds: durationSeconds
        )
        items.append(item)
        refreshSavedOrder()
        return item
    }

    /// The destination is the item's final zero-based index in the list.
    @discardableResult
    public func moveItem(id: UUID, toIndex: Int) throws -> Bool {
        guard items.indices.contains(toIndex),
              let source = items.firstIndex(where: { $0.id == id }),
              source != toIndex else { return false }

        var reordered = items
        let item = reordered.remove(at: source)
        reordered.insert(item, at: toIndex)
        try saveOrder(reordered)
        items = reordered
        return true
    }

    @discardableResult
    public func removeItem(id: UUID) throws -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let item = items[index]
        if fileManager.fileExists(atPath: item.fileURL.path) {
            try trasher.trashItem(at: item.fileURL)
        }
        items.remove(at: index)
        refreshSavedOrder()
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
        refreshSavedOrder()
        return count
    }

    // MARK: - Helpers

    private func saveOrder(_ orderedItems: [ClotheslineItem]) throws {
        let names = orderedItems.map { $0.fileURL.lastPathComponent }
        try JSONEncoder().encode(names).write(to: orderURL, options: .atomic)
    }

    private func refreshSavedOrder() {
        // Media changes already succeeded. A stale order can be reconciled on load.
        guard fileManager.fileExists(atPath: orderURL.path) else { return }
        try? saveOrder(items)
    }

    private func uniqueHangFileURL(extension ext: String, for now: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let baseStamp = formatter.string(from: now)
        let ms = Int((now.timeIntervalSince1970 * 1000).truncatingRemainder(dividingBy: 1000))
        var suffix = ms
        while suffix < 1000 {
            let name = String(format: "ScreenMark_Hang_%@_%03d.\(ext)", baseStamp, suffix)
            let url = stagingDirectory.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: url.path) {
                return url
            }
            suffix += 1
        }
        throw NSError(domain: "ClotheslineStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not allocate unique hang filename"])
    }

    private func moveItemReplacingIfNeeded(from source: URL, to destination: URL) throws {
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        do {
            try fileManager.moveItem(at: source, to: destination)
        } catch {
            try fileManager.copyItem(at: source, to: destination)
            try? fileManager.removeItem(at: source)
        }
    }

    private static func item(fromExistingFile url: URL) -> ClotheslineItem? {
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate)
            ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? Date()
        let ext = url.pathExtension.lowercased()
        if ext == "mp4" {
            return ClotheslineItem(
                id: UUID(),
                fileURL: url,
                createdAt: created,
                pixelWidth: 0,
                pixelHeight: 0,
                displayName: url.lastPathComponent,
                mediaKind: .video,
                durationSeconds: nil
            )
        }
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
            displayName: url.lastPathComponent,
            mediaKind: .image,
            durationSeconds: nil
        )
    }
}
