import Foundation

public struct AnnotationDocument: Equatable, Sendable {
    public private(set) var items: [AnnotationItem]
    private var undoStack: [[AnnotationItem]]
    private var redoStack: [[AnnotationItem]]
    private let maxUndoDepth: Int

    public init(items: [AnnotationItem] = [], maxUndoDepth: Int = 100) {
        self.items = items
        self.undoStack = []
        self.redoStack = []
        self.maxUndoDepth = maxUndoDepth
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var isEmpty: Bool { items.isEmpty }

    public var hasAutoErasingItems: Bool {
        items.contains { ($0.autoEraseDuration ?? 0) > 0 }
    }

    public mutating func append(_ item: AnnotationItem) {
        pushUndoSnapshot()
        items.append(item)
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(items)
        items = previous
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(items)
        items = next
        return true
    }

    public mutating func clear() {
        guard !items.isEmpty else { return }
        pushUndoSnapshot()
        items.removeAll()
    }

    public func items(forDisplay displayID: UInt32?) -> [AnnotationItem] {
        guard let displayID else { return items }
        return items.filter { $0.displayID == nil || $0.displayID == displayID }
    }

    public func item(id: UUID) -> AnnotationItem? {
        items.first { $0.id == id }
    }

    public func hitItem(at point: Point2D, displayID: UInt32? = nil, tolerance: Double = 10.0) -> AnnotationItem? {
        for item in items.reversed() {
            if let displayID, let itemDisplay = item.displayID, itemDisplay != displayID {
                continue
            }
            if GeometryEngine.hitTest(item: item, at: point, tolerance: tolerance) {
                return item
            }
        }
        return nil
    }

    public func hitItemID(at point: Point2D, displayID: UInt32? = nil, tolerance: Double = 10.0) -> UUID? {
        hitItem(at: point, displayID: displayID, tolerance: tolerance)?.id
    }

    @discardableResult
    public mutating func moveItem(id: UUID, dx: Double, dy: Double) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        pushUndoSnapshot()
        items[idx].geometry = items[idx].geometry.translated(dx: dx, dy: dy)
        return true
    }

    public func hitTextItem(at point: Point2D, displayID: UInt32? = nil, tolerance: Double = 10.0) -> AnnotationItem? {
        for item in items.reversed() {
            if let displayID, let itemDisplay = item.displayID, itemDisplay != displayID {
                continue
            }
            if case .text = item.geometry,
               GeometryEngine.hitTest(item: item, at: point, tolerance: tolerance) {
                return item
            }
        }
        return nil
    }

    @discardableResult
    public mutating func updateItem(id: UUID, newItem: AnnotationItem) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        pushUndoSnapshot()
        items[idx] = newItem
        return true
    }

    @discardableResult
    public mutating func removeItem(id: UUID) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        pushUndoSnapshot()
        items.remove(at: idx)
        return true
    }

    /// Deletes the topmost annotation hit at `point`. Returns true if an item was removed.
    @discardableResult
    public mutating func eraseItem(at point: Point2D, displayID: UInt32? = nil, tolerance: Double = 10.0) -> Bool {
        for idx in items.indices.reversed() {
            if let displayID, let itemDisplay = items[idx].displayID, itemDisplay != displayID {
                continue
            }
            if GeometryEngine.hitTest(item: items[idx], at: point, tolerance: tolerance) {
                pushUndoSnapshot()
                items.remove(at: idx)
                return true
            }
        }
        return false
    }

    /// Deletes all annotations whose bounding box intersects `selectionRect` (used by Cmd-drag select delete).
    @discardableResult
    public mutating func deleteItems(intersecting selectionRect: Rect2D, displayID: UInt32? = nil) -> Int {
        let matchingIDs = Set(
            items.filter { item in
                if let displayID, let itemDisplay = item.displayID, itemDisplay != displayID {
                    return false
                }
                return GeometryEngine.boundingBox(of: item).intersects(selectionRect)
            }.map(\.id)
        )
        guard !matchingIDs.isEmpty else { return 0 }
        pushUndoSnapshot()
        items.removeAll { matchingIDs.contains($0.id) }
        return matchingIDs.count
    }

    /// Prunes expired auto-erase annotations without polluting undo history. Returns count removed.
    @discardableResult
    public mutating func pruneExpired(at now: TimeInterval) -> Int {
        let before = items.count
        items.removeAll { $0.isExpired(at: now) }
        return before - items.count
    }

    private mutating func pushUndoSnapshot() {
        undoStack.append(items)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
    }
}
