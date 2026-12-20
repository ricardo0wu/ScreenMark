import Foundation

public struct UndoCoalescingKey: Equatable, Hashable, Sendable {
    public let itemID: UUID
    public let action: String

    public init(itemID: UUID, action: String) {
        self.itemID = itemID
        self.action = action
    }
}

public struct AnnotationDocument: Equatable, Sendable {
    public private(set) var items: [AnnotationItem]
    private var undoStack: [[AnnotationItem]]
    private var redoStack: [[AnnotationItem]]
    private let maxUndoDepth: Int
    private var lastCoalescingKey: UndoCoalescingKey?
    private var lastCoalescingTimestamp: TimeInterval?

    public init(items: [AnnotationItem] = [], maxUndoDepth: Int = 100) {
        self.items = items
        self.undoStack = []
        self.redoStack = []
        self.maxUndoDepth = maxUndoDepth
        self.lastCoalescingKey = nil
        self.lastCoalescingTimestamp = nil
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }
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
        lastCoalescingKey = nil
        lastCoalescingTimestamp = nil
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(items)
        items = next
        lastCoalescingKey = nil
        lastCoalescingTimestamp = nil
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

    /// Smart selection/drag picker designed for closely spaced lines and annotations:
    /// 1. If a newer item (drawn after `currentlySelectedID`) is strictly hit, pick that newer item.
    /// 2. If `currentlySelectedID` is hit on its stroke OR along its blue selection border edge (±8pt), keep & drag it.
    /// 3. Strict stroke hit (`tolerance = 9pt`), newest-drawn first.
    /// 4. Anywhere inside `currentlySelectedID`'s selection box.
    /// 5. Generous edge-proximity hit (`tolerance = 16pt`), newest-drawn first.
    public func pickMovableItem(
        at point: Point2D,
        displayID: UInt32? = nil,
        currentlySelectedID: UUID? = nil
    ) -> AnnotationItem? {
        let visible = items(forDisplay: displayID)
        guard !visible.isEmpty else { return nil }

        let selectedIndex = currentlySelectedID.flatMap { id in visible.firstIndex(where: { $0.id == id }) }

        // 1. Prefer any item drawn AFTER the currently selected one if strictly under the cursor
        if let selIdx = selectedIndex, selIdx + 1 < visible.count {
            for item in visible[(selIdx + 1)...].reversed() {
                if GeometryEngine.hitTest(item: item, at: point, tolerance: 8.5) {
                    return item
                }
            }
        }

        // 2. If currently selected item is grabbed on its stroke or near its blue selection border edge, drag it!
        if let selIdx = selectedIndex {
            let selected = visible[selIdx]
            let box = GeometryEngine.boundingBox(of: selected).expanded(by: 5)
            let onBorderEdge = box.expanded(by: 8.0).contains(point)
                && !(box.insetBy(dx: 8.0, dy: 8.0).width > 0
                     && box.insetBy(dx: 8.0, dy: 8.0).height > 0
                     && box.insetBy(dx: 8.0, dy: 8.0).contains(point))
            if GeometryEngine.hitTest(item: selected, at: point, tolerance: 10.0) || onBorderEdge {
                return selected
            }
        }

        // 3. Strict stroke hit, newest-drawn (later-drawn) first
        for item in visible.reversed() {
            if GeometryEngine.hitTest(item: item, at: point, tolerance: 9.0) {
                return item
            }
        }

        // 4. Inside currently selected item's selection box
        if let selIdx = selectedIndex {
            let selected = visible[selIdx]
            let box = GeometryEngine.boundingBox(of: selected).expanded(by: 5)
            if box.contains(point) {
                return selected
            }
        }

        // 5. Generous edge-proximity hit for thin lines/strokes, newest-drawn first
        for item in visible.reversed() {
            if GeometryEngine.hitTest(item: item, at: point, tolerance: 16.0) {
                return item
            }
        }

        return nil
    }

    @discardableResult
    public mutating func moveItem(
        id: UUID,
        dx: Double,
        dy: Double,
        coalescingKey: UndoCoalescingKey? = nil,
        timestamp: TimeInterval = Date().timeIntervalSinceReferenceDate,
        coalescingWindow: TimeInterval = 0.35
    ) -> Bool {
        guard dx != 0 || dy != 0, let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        pushUndoSnapshot(
            coalescingKey: coalescingKey?.itemID == id ? coalescingKey : nil,
            timestamp: timestamp,
            coalescingWindow: coalescingWindow
        )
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
    public mutating func updateItem(
        id: UUID,
        newItem: AnnotationItem,
        coalescingKey: UndoCoalescingKey? = nil,
        timestamp: TimeInterval = Date().timeIntervalSinceReferenceDate,
        coalescingWindow: TimeInterval = 0.35
    ) -> Bool {
        guard newItem.id == id, let idx = items.firstIndex(where: { $0.id == id }),
              items[idx] != newItem else { return false }
        pushUndoSnapshot(
            coalescingKey: coalescingKey?.itemID == id ? coalescingKey : nil,
            timestamp: timestamp,
            coalescingWindow: coalescingWindow
        )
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

    private mutating func pushUndoSnapshot(
        coalescingKey: UndoCoalescingKey? = nil,
        timestamp: TimeInterval = Date().timeIntervalSinceReferenceDate,
        coalescingWindow: TimeInterval = 0.35
    ) {
        if let key = coalescingKey,
           key == lastCoalescingKey,
           let lastTs = lastCoalescingTimestamp,
           timestamp >= lastTs,
           (timestamp - lastTs) <= coalescingWindow,
           redoStack.isEmpty,
           !undoStack.isEmpty {
            lastCoalescingTimestamp = timestamp
            return
        }

        undoStack.append(items)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
        lastCoalescingKey = coalescingKey
        lastCoalescingTimestamp = coalescingKey != nil ? timestamp : nil
    }
}
