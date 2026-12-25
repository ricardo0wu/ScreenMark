import Foundation
import Testing
@testable import ScreenMarkCore

private final class MockFileTrasher: FileTrashing, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var trashedURLs: [URL] = []

    func trashItem(at url: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        trashedURLs.append(url)
    }

    var trashedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return trashedURLs.count
    }
}

@Suite("ClotheslineStore")
struct ClotheslineStoreTests {
    private func makeStore() -> (ClotheslineStore, URL, MockFileTrasher) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineTests-\(UUID().uuidString)", isDirectory: true)
        let trasher = MockFileTrasher()
        let store = ClotheslineStore(stagingDirectory: dir, trasher: trasher)
        return (store, dir, trasher)
    }

    private func tinyPNG() -> Data {
        Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    @Test("addItem writes PNG and appends to items")
    func addItem() throws {
        let (store, dir, _) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let item = try store.addItem(pngData: tinyPNG(), pixelWidth: 40, pixelHeight: 32)
        #expect(store.items.count == 1)
        #expect(item.id == store.items[0].id)
        #expect(FileManager.default.fileExists(atPath: item.fileURL.path))
        #expect(item.fileURL.path.hasPrefix(dir.path))
        #expect(item.fileURL.lastPathComponent.hasPrefix("ScreenMark_Hang_"))
    }

    @Test("collision-safe timestamped filenames")
    func collisionNaming() throws {
        let (store, dir, _) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSince1970: 1_700_000_000.123)
        let a = try store.addItem(pngData: tinyPNG(), pixelWidth: 1, pixelHeight: 1, now: now)
        let b = try store.addItem(pngData: tinyPNG(), pixelWidth: 1, pixelHeight: 1, now: now)
        #expect(a.fileURL != b.fileURL)
        #expect(store.items.count == 2)
    }

    @Test("loadExistingItems restores pngs oldest to newest")
    func reloadPersistence() throws {
        let (store, dir, _) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try store.addItem(pngData: tinyPNG(), pixelWidth: 10, pixelHeight: 10, now: Date(timeIntervalSince1970: 100))
        _ = try store.addItem(pngData: tinyPNG(), pixelWidth: 20, pixelHeight: 20, now: Date(timeIntervalSince1970: 200))

        let fresh = ClotheslineStore(stagingDirectory: dir)
        fresh.loadExistingItems()
        #expect(fresh.items.count == 2)
        #expect(fresh.items[0].createdAt <= fresh.items[1].createdAt)
    }

    @Test("removeItem trashes single file")
    func singleTrash() throws {
        let (store, dir, trasher) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = try store.addItem(pngData: tinyPNG(), pixelWidth: 8, pixelHeight: 8)
        #expect(try store.removeItem(id: item.id))
        #expect(store.items.isEmpty)
        #expect(trasher.trashedCount == 1)
        #expect(trasher.trashedURLs.first == item.fileURL)
    }

    @Test("moves use final indices and preserve the order of images and videos across restarts")
    func persistentMoves() throws {
        let (store, dir, trasher) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSince1970: 100)
        let a = try store.addItem(pngData: tinyPNG(), pixelWidth: 8, pixelHeight: 8, now: now)
        let source = dir.appendingPathComponent("clip.mp4")
        try Data([0x01]).write(to: source)
        let b = try store.addVideoItem(from: source, pixelWidth: 10, pixelHeight: 10, durationSeconds: 1)
        let c = try store.addItem(pngData: tinyPNG(), pixelWidth: 9, pixelHeight: 9, now: now)

        #expect(try store.moveItem(id: a.id, toIndex: 2))
        #expect(store.items == [b, c, a])
        #expect(trasher.trashedCount == 0)
        #expect(try Data(contentsOf: a.fileURL) == tinyPNG())
        #expect(try Data(contentsOf: b.fileURL) == Data([0x01]))
        let fresh = ClotheslineStore(stagingDirectory: dir, trasher: trasher)
        #expect(fresh.loadExistingItems().map(\.displayName) == [b, c, a].map(\.displayName))

        let reloaded = fresh.items
        #expect(try fresh.moveItem(id: reloaded[1].id, toIndex: 0))
        #expect(fresh.items.map(\.displayName) == [c, b, a].map(\.displayName))
        try FileManager.default.removeItem(at: b.fileURL)
        #expect(try fresh.removeItem(id: reloaded[0].id))
        let d = try fresh.addItem(pngData: tinyPNG(), pixelWidth: 12, pixelHeight: 12, now: now)
        #expect(fresh.loadExistingItems().map(\.displayName) == [c, a, d].map(\.displayName))
    }

    @Test("unknown, unchanged, and out-of-bounds moves do not update order")
    func ignoreInvalidMoves() throws {
        let (store, dir, _) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = try store.addItem(pngData: tinyPNG(), pixelWidth: 8, pixelHeight: 8)
        #expect(try !store.moveItem(id: UUID(), toIndex: 0))
        for index in [-1, 0, 1] {
            #expect(try !store.moveItem(id: item.id, toIndex: index))
        }
        #expect(store.items == [item])
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(".order.json").path))
    }

    @Test("missing, duplicate, unknown, and malformed order entries never hide media")
    func resilientOrder() throws {
        let (store, dir, _) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        for _ in 0..<3 {
            try store.addItem(pngData: tinyPNG(), pixelWidth: 8, pixelHeight: 8, now: Date(timeIntervalSince1970: 100))
        }
        let chronological = store.loadExistingItems().map(\.displayName)
        let orderURL = dir.appendingPathComponent(".order.json")
        let names = ["removed.png", chronological[2], chronological[2]]
        try JSONEncoder().encode(names).write(to: orderURL)
        #expect(store.loadExistingItems().map(\.displayName) == [chronological[2], chronological[0], chronological[1]])
        try Data("corrupt".utf8).write(to: orderURL)
        #expect(store.loadExistingItems().map(\.displayName) == chronological)
    }

    @Test("failed order write leaves the displayed order unchanged")
    func moveFailure() throws {
        let (store, dir, _) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSince1970: 100)
        let a = try store.addItem(pngData: tinyPNG(), pixelWidth: 8, pixelHeight: 8, now: now)
        let b = try store.addItem(pngData: tinyPNG(), pixelWidth: 9, pixelHeight: 9, now: now)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".order.json"), withIntermediateDirectories: false)
        #expect(throws: (any Error).self) {
            try store.moveItem(id: b.id, toIndex: 0)
        }
        #expect(store.items == [a, b])
    }

    @Test("addVideoItem moves mp4 into staging and restores on reload")
    func addVideoItem() throws {
        let (store, dir, _) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineSource-\(UUID().uuidString).mp4")
        try Data([0x00, 0x00, 0x00, 0x1C]).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let item = try store.addVideoItem(from: source, pixelWidth: 640, pixelHeight: 480, durationSeconds: 12.4)
        #expect(item.mediaKind == .video)
        #expect(item.fileURL.pathExtension.lowercased() == "mp4")
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(FileManager.default.fileExists(atPath: item.fileURL.path))
        let fresh = ClotheslineStore(stagingDirectory: dir)
        fresh.loadExistingItems()
        #expect(fresh.items.count == 1)
        #expect(fresh.items[0].mediaKind == .video)
    }

    @Test("collectAll trashes png and mp4 together")
    func collectAllMixedMedia() throws {
        let (store, dir, trasher) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try store.addItem(pngData: tinyPNG(), pixelWidth: 8, pixelHeight: 8)
        let source = dir.appendingPathComponent("clip.mp4")
        try Data([0x00]).write(to: source)
        _ = try store.addVideoItem(from: source, pixelWidth: 10, pixelHeight: 10, durationSeconds: 1)
        let count = try store.collectAll()
        #expect(count == 2)
        #expect(trasher.trashedCount == 2)
    }

    @Test("collectAll trashes every hung file")
    func collectAllTrash() throws {
        let (store, dir, trasher) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try store.addItem(pngData: tinyPNG(), pixelWidth: 8, pixelHeight: 8)
        _ = try store.addItem(pngData: tinyPNG(), pixelWidth: 9, pixelHeight: 9)
        let count = try store.collectAll()
        #expect(count == 2)
        #expect(store.items.isEmpty)
        #expect(trasher.trashedCount == 2)
    }

    @Test("removeItem tolerates missing file on disk")
    func missingFileResilience() throws {
        let (store, dir, trasher) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = try store.addItem(pngData: tinyPNG(), pixelWidth: 8, pixelHeight: 8)
        try FileManager.default.removeItem(at: item.fileURL)
        #expect(try store.removeItem(id: item.id))
        #expect(store.items.isEmpty)
        #expect(trasher.trashedCount == 0)
    }
}
