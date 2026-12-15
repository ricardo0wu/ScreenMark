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

    /// Deletes the topmost annotation hit at `point`. Returns true if an item was removed.
    @discardableResult
    public mutating func eraseItem(at point: Point2D, tolerance: Double = 10.0) -> Bool {
        for idx in items.indices.reversed() {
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
    public mutating func deleteItems(intersecting selectionRect: Rect2D) -> Int {
        let matchingIDs = Set(
            items.filter { GeometryEngine.boundingBox(of: $0).intersects(selectionRect) }.map(\.id)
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
