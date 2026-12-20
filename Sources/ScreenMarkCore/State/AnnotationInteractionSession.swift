import Foundation

public struct PointerModifiers: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let shift = PointerModifiers(rawValue: 1 << 0)
    public static let option = PointerModifiers(rawValue: 1 << 1)
    public static let command = PointerModifiers(rawValue: 1 << 2)
    public static let control = PointerModifiers(rawValue: 1 << 3)
}

public enum InteractionCursorHint: Equatable, Sendable {
    case arrow
    case crosshair
    case iBeam
    case openHand
    case closedHand
    case pointingHand
    case disappearingItem
    case eraser
    case resizeLeftRight
    case resizeUpDown
}

public struct TextEditorRequest: Equatable, Sendable {
    public let origin: Point2D
    public let initialText: String
    public let fontSize: Double
    public let style: StrokeColorStyle
    public let editingItem: AnnotationItem?

    public init(
        origin: Point2D,
        initialText: String,
        fontSize: Double,
        style: StrokeColorStyle,
        editingItem: AnnotationItem? = nil
    ) {
        self.origin = origin
        self.initialText = initialText
        self.fontSize = fontSize
        self.style = style
        self.editingItem = editingItem
    }
}

public enum InteractionEffect: Equatable, Sendable {
    case commitNew(AnnotationItem)
    case updateExisting(id: UUID, item: AnnotationItem, coalescingKey: UndoCoalescingKey?)
    case moveExisting(id: UUID, dx: Double, dy: Double, coalescingKey: UndoCoalescingKey?)
    case removeExisting(id: UUID)
    case eraseAt(point: Point2D)
    case deleteIntersecting(rect: Rect2D)
    case openTextEditor(TextEditorRequest)
    case requestMosaicPrewarm(pixelSize: Double)
}

public struct InteractionConfiguration: Equatable, Sendable {
    public var allowedTools: Set<DrawingTool>
    public var allowCommandMarqueeDelete: Bool
    public var allowSpaceHoldToSelect: Bool
    public var allowAutoEraseControlInvert: Bool
    public var mosaicBlockMode: Bool
    public var overrideLineWidth: Double?
    public var overrideHighlighterWidth: Double?
    public var overrideFontSize: Double?
    public var overrideMosaicPixelSize: Double?
    public var overrideMosaicBrushWidth: Double?

    public init(
        allowedTools: Set<DrawingTool> = Set(DrawingTool.allCases),
        allowCommandMarqueeDelete: Bool = true,
        allowSpaceHoldToSelect: Bool = true,
        allowAutoEraseControlInvert: Bool = true,
        mosaicBlockMode: Bool = false,
        overrideLineWidth: Double? = nil,
        overrideHighlighterWidth: Double? = nil,
        overrideFontSize: Double? = nil,
        overrideMosaicPixelSize: Double? = nil,
        overrideMosaicBrushWidth: Double? = nil
    ) {
        self.allowedTools = allowedTools
        self.allowCommandMarqueeDelete = allowCommandMarqueeDelete
        self.allowSpaceHoldToSelect = allowSpaceHoldToSelect
        self.allowAutoEraseControlInvert = allowAutoEraseControlInvert
        self.mosaicBlockMode = mosaicBlockMode
        self.overrideLineWidth = overrideLineWidth
        self.overrideHighlighterWidth = overrideHighlighterWidth
        self.overrideFontSize = overrideFontSize
        self.overrideMosaicPixelSize = overrideMosaicPixelSize
        self.overrideMosaicBrushWidth = overrideMosaicBrushWidth
    }

    public static let desktopDefault = InteractionConfiguration()

    public static let regionCaptureDefault = InteractionConfiguration(
        allowedTools: Set(DrawingTool.allCases),
        allowCommandMarqueeDelete: true,
        allowSpaceHoldToSelect: false,
        allowAutoEraseControlInvert: false,
        mosaicBlockMode: false
    )
}

/// Pure, AppKit-free annotation interaction state machine shared between the desktop
/// `AnnotationCanvasView` and the interactive `RegionCaptureView`.
public struct AnnotationInteractionSession: Sendable {
    private enum TransformOperation: Sendable {
        case moving(original: AnnotationItem, start: Point2D, delta: Point2D, hasMoved: Bool, fromTextTool: Bool)
        case resizingHandle(original: AnnotationItem, handle: TransformHandle, previewItem: AnnotationItem, hasChanged: Bool)
    }

    private struct ActiveDraw: Sendable {
        var tool: DrawingTool
        var start: Point2D
        var points: [Point2D]
        var style: StrokeColorStyle
    }

    public var configuration: InteractionConfiguration
    public var numberedBubbleCounter = NumberedBubbleCounter()

    public var selectedItemID: UUID?
    public private(set) var hoveredItemID: UUID?
    public private(set) var hoveredMovableID: UUID?
    public private(set) var hoveredHandle: TransformHandle?
    public private(set) var isDeleteBadgeHovered: Bool = false
    public private(set) var draftItem: AnnotationItem?
    public private(set) var selectionRect: Rect2D?
    public private(set) var isSpaceHeld: Bool = false

    private var activeTransform: TransformOperation?
    private var activeDraw: ActiveDraw?
    private var isCommandSelecting: Bool = false
    private var commandDragStart: Point2D?

    public init(configuration: InteractionConfiguration = .desktopDefault) {
        self.configuration = configuration
    }

    public var isActivelyDragging: Bool {
        activeTransform != nil || activeDraw != nil || isCommandSelecting
    }

    public var previewDraftItem: AnnotationItem? {
        if let transform = activeTransform {
            switch transform {
            case .moving(let orig, _, let delta, let hasMoved, _):
                guard hasMoved else { return nil }
                var moved = orig
                moved.geometry = orig.geometry.translated(dx: delta.x, dy: delta.y)
                return moved
            case .resizingHandle(_, _, let preview, let hasChanged):
                return hasChanged ? preview : nil
            }
        }
        return draftItem
    }

    public func hiddenItemID(editingTextItemID: UUID? = nil) -> UUID? {
        if let editingTextItemID { return editingTextItemID }
        if let transform = activeTransform {
            switch transform {
            case .moving(let orig, _, _, let hasMoved, _):
                return hasMoved ? orig.id : nil
            case .resizingHandle(let orig, _, _, let hasChanged):
                return hasChanged ? orig.id : nil
            }
        }
        return nil
    }

    public mutating func setSpaceHeld(_ held: Bool) {
        guard configuration.allowSpaceHoldToSelect else { return }
        isSpaceHeld = held
    }

    /// Resets transient pointer/keyboard interaction state (Space hold, drags, drafts, marquee)
    /// without destroying selection unless needed. Returns true if any state changed.
    @discardableResult
    public mutating func resetTransientState() -> Bool {
        let hadTransient =
            isSpaceHeld ||
            draftItem != nil ||
            activeDraw != nil ||
            activeTransform != nil ||
            isCommandSelecting ||
            selectionRect != nil ||
            commandDragStart != nil

        isSpaceHeld = false
        draftItem = nil
        activeDraw = nil
        activeTransform = nil
        isCommandSelecting = false
        selectionRect = nil
        commandDragStart = nil
        return hadTransient
    }

    public mutating func clearAllState() {
        _ = resetTransientState()
        selectedItemID = nil
        hoveredItemID = nil
        hoveredMovableID = nil
        hoveredHandle = nil
        isDeleteBadgeHovered = false
    }

    public func cursorHint(
        activeTool: DrawingTool,
        modifiers: PointerModifiers
    ) -> InteractionCursorHint {
        if isDeleteBadgeHovered {
            return .pointingHand
        }
        if let transform = activeTransform {
            switch transform {
            case .moving(_, _, _, let hasMoved, _):
                if hasMoved { return .closedHand }
            case .resizingHandle(_, let handle, _, _):
                return cursorHint(for: handle)
            }
        }
        if let handle = hoveredHandle {
            return cursorHint(for: handle)
        }
        if configuration.allowCommandMarqueeDelete && modifiers.contains(.command) {
            return .disappearingItem
        }
        if configuration.allowSpaceHoldToSelect && isSpaceHeld {
            return hoveredMovableID != nil ? .openHand : .arrow
        }
        switch activeTool {
        case .select:
            return hoveredMovableID != nil ? .openHand : .arrow
        case .text:
            return hoveredMovableID != nil ? .openHand : .iBeam
        case .eraser:
            return .eraser
        case .freehand, .highlighter, .line, .arrow, .rectangle, .circle, .mosaic, .gaussianBlur:
            return .crosshair
        case .numberedBubble:
            return .crosshair
        }
    }

    private func cursorHint(for handle: TransformHandle) -> InteractionCursorHint {
        switch handle {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .topRight, .bottomLeft, .bottomRight, .startPoint, .endPoint:
            return .crosshair
        }
    }

    /// Handles pointer hover updates. Returns `true` if a canvas redraw is needed.
    @discardableResult
    public mutating func pointerMoved(
        to point: Point2D,
        modifiers: PointerModifiers,
        activeTool: DrawingTool,
        document: AnnotationDocument,
        displayID: UInt32?
    ) -> Bool {
        let shouldHighlightDelete = activeTool == .eraser || (configuration.allowCommandMarqueeDelete && modifiers.contains(.command))
        let shouldHighlightAnyMovable = !shouldHighlightDelete && (activeTool == .select || (configuration.allowSpaceHoldToSelect && isSpaceHeld))
        let shouldHighlightTextMovable = !shouldHighlightDelete && activeTool == .text

        var needsRedraw = false

        var newDeleteHover = false
        var newHandleHover: TransformHandle? = nil
        if let selID = selectedItemID, let selItem = document.item(id: selID) {
            newDeleteHover = GeometryEngine.hitTestDeleteBadge(for: selItem, at: point)
            if !newDeleteHover && !shouldHighlightDelete {
                newHandleHover = GeometryEngine.hitTestTransformHandle(for: selItem, at: point, tolerance: 10.0)
            }
        }
        if newDeleteHover != isDeleteBadgeHovered {
            isDeleteBadgeHovered = newDeleteHover
            needsRedraw = true
        }
        if newHandleHover != hoveredHandle {
            hoveredHandle = newHandleHover
            needsRedraw = true
        }

        if shouldHighlightDelete {
            let newHover = document.hitItemID(at: point, displayID: displayID)
            if newHover != hoveredItemID {
                hoveredItemID = newHover
                needsRedraw = true
            }
            if hoveredMovableID != nil {
                hoveredMovableID = nil
                needsRedraw = true
            }
        } else if shouldHighlightAnyMovable {
            if hoveredItemID != nil {
                hoveredItemID = nil
                needsRedraw = true
            }
            if newHandleHover != nil {
                if hoveredMovableID != nil {
                    hoveredMovableID = nil
                    needsRedraw = true
                }
            } else {
                let newMovable = document.pickMovableItem(
                    at: point,
                    displayID: displayID,
                    currentlySelectedID: selectedItemID
                )?.id
                if newMovable != hoveredMovableID {
                    hoveredMovableID = newMovable
                    needsRedraw = true
                }
            }
        } else if shouldHighlightTextMovable {
            if hoveredItemID != nil {
                hoveredItemID = nil
                needsRedraw = true
            }
            let newTextHover = document.hitTextItem(at: point, displayID: displayID)?.id
            if newTextHover != hoveredMovableID {
                hoveredMovableID = newTextHover
                needsRedraw = true
            }
        } else {
            if hoveredItemID != nil || hoveredMovableID != nil {
                hoveredItemID = nil
                hoveredMovableID = nil
                needsRedraw = true
            }
        }

        return needsRedraw
    }

    public mutating func pointerDown(
        at point: Point2D,
        clickCount: Int,
        modifiers: PointerModifiers,
        activeTool: DrawingTool,
        document: AnnotationDocument,
        settings: AppSettings,
        nextStyle: () -> StrokeColorStyle,
        displayID: UInt32?
    ) -> [InteractionEffect] {
        guard configuration.allowedTools.contains(activeTool) else { return [] }
        // 1. Top-right `×` delete badge on the currently selected item
        if let selID = selectedItemID, let selItem = document.item(id: selID) {
            if GeometryEngine.hitTestDeleteBadge(for: selItem, at: point) {
                selectedItemID = nil
                isDeleteBadgeHovered = false
                hoveredHandle = nil
                hoveredMovableID = nil
                return [.removeExisting(id: selID)]
            }

            // 2. Interactive transform handle (endpoint / corner / edge) on the selected item
            if activeTool != .eraser && !(configuration.allowCommandMarqueeDelete && modifiers.contains(.command)),
               let handle = GeometryEngine.hitTestTransformHandle(for: selItem, at: point, tolerance: 10.0) {
                hoveredHandle = handle
                activeTransform = .resizingHandle(
                    original: selItem,
                    handle: handle,
                    previewItem: selItem,
                    hasChanged: false
                )
                return []
            }
        }

        // 3. Command-click / Command-drag marquee deletion
        if configuration.allowCommandMarqueeDelete && modifiers.contains(.command) {
            selectedItemID = nil
            hoveredHandle = nil
            isCommandSelecting = true
            commandDragStart = point
            selectionRect = Rect2D(from: point, to: point)
            return []
        }

        // 4. Double-clicking existing text with any non-eraser tool opens inline text editor
        if configuration.allowedTools.contains(.text), activeTool != .eraser,
           clickCount >= 2,
           let existingText = document.hitTextItem(at: point, displayID: displayID),
           case .text(let origin, let content, let fontSize) = existingText.geometry {
            selectedItemID = nil
            hoveredMovableID = nil
            hoveredHandle = nil
            return [.openTextEditor(TextEditorRequest(
                origin: origin,
                initialText: content,
                fontSize: fontSize,
                style: existingText.style,
                editingItem: existingText
            ))]
        }

        // 5. Select/Move tool OR Space-hold grabs and drags any existing annotation
        if activeTool == .select || (configuration.allowSpaceHoldToSelect && isSpaceHeld) {
            if let hit = document.pickMovableItem(
                at: point,
                displayID: displayID,
                currentlySelectedID: selectedItemID
            ) {
                selectedItemID = hit.id
                hoveredHandle = nil
                activeTransform = .moving(
                    original: hit,
                    start: point,
                    delta: Point2D(x: 0, y: 0),
                    hasMoved: false,
                    fromTextTool: false
                )
            } else {
                selectedItemID = nil
                hoveredHandle = nil
            }
            return []
        }

        switch activeTool {
        case .select:
            return []

        case .eraser:
            selectedItemID = nil
            hoveredItemID = nil
            hoveredHandle = nil
            return [.eraseAt(point: point)]

        case .text:
            if let existingText = document.hitTextItem(at: point, displayID: displayID) {
                selectedItemID = existingText.id
                hoveredHandle = nil
                activeTransform = .moving(
                    original: existingText,
                    start: point,
                    delta: Point2D(x: 0, y: 0),
                    hasMoved: false,
                    fromTextTool: true
                )
                return []
            } else {
                selectedItemID = nil
                hoveredHandle = nil
                let fontSize = configuration.overrideFontSize ?? settings.textFontSize
                return [.openTextEditor(TextEditorRequest(
                    origin: point,
                    initialText: "",
                    fontSize: fontSize,
                    style: nextStyle(),
                    editingItem: nil
                ))]
            }

        case .numberedBubble:
            selectedItemID = nil
            hoveredHandle = nil
            let number = numberedBubbleCounter.takeNext()
            let badge = AnnotationItem(
                geometry: .numberedBubble(origin: point, number: number),
                style: nextStyle(),
                lineWidth: resolvedLineWidth(settings: settings)
            )
            return [.commitNew(badge)]

        case .freehand, .highlighter, .line, .arrow, .rectangle, .circle, .mosaic, .gaussianBlur:
            selectedItemID = nil
            hoveredHandle = nil
            let style = nextStyle()
            activeDraw = ActiveDraw(tool: activeTool, start: point, points: [point], style: style)
            var effects: [InteractionEffect] = []
            if activeTool == .mosaic {
                effects.append(.requestMosaicPrewarm(pixelSize: resolvedMosaicPixelSize(settings: settings)))
            }
            updateDraft(to: point, modifiers: modifiers, settings: settings)
            return effects
        }
    }

    public mutating func pointerDragged(
        to rawPoint: Point2D,
        modifiers: PointerModifiers,
        activeTool: DrawingTool,
        settings: AppSettings,
        clampRect: Rect2D? = nil
    ) -> [InteractionEffect] {
        guard configuration.allowedTools.contains(activeTool) else { return [] }
        let point: Point2D
        if let clampRect {
            point = Point2D(
                x: min(max(clampRect.minX, rawPoint.x), clampRect.maxX),
                y: min(max(clampRect.minY, rawPoint.y), clampRect.maxY)
            )
        } else {
            point = rawPoint
        }

        if let transform = activeTransform {
            switch transform {
            case .moving(let orig, let start, _, var hasMoved, let fromTextTool):
                let dx = point.x - start.x
                let dy = point.y - start.y
                if !hasMoved && hypot(dx, dy) >= 4.0 {
                    hasMoved = true
                }
                let delta = hasMoved ? Point2D(x: dx, y: dy) : Point2D(x: 0, y: 0)
                activeTransform = .moving(
                    original: orig,
                    start: start,
                    delta: delta,
                    hasMoved: hasMoved,
                    fromTextTool: fromTextTool
                )
                return []

            case .resizingHandle(let orig, let handle, _, _):
                var updated = orig
                updated.geometry = GeometryEngine.applyingTransformHandle(
                    handle,
                    to: orig.geometry,
                    currentPoint: point,
                    preserveAspectOrSnap: modifiers.contains(.shift)
                )
                activeTransform = .resizingHandle(
                    original: orig,
                    handle: handle,
                    previewItem: updated,
                    hasChanged: true
                )
                return []
            }
        }

        if isCommandSelecting, let start = commandDragStart {
            selectionRect = Rect2D(from: start, to: point)
            return []
        }

        if activeTool == .eraser {
            return [.eraseAt(point: point)]
        }

        advanceDraft(to: point, modifiers: modifiers, settings: settings)
        return []
    }

    private mutating func advanceDraft(to point: Point2D, modifiers: PointerModifiers, settings: AppSettings) {
        guard let tool = activeDraw?.tool else { return }
        // Release the preview's copy of the point buffer before appending the next sample.
        draftItem = nil
        if (tool == .freehand || tool == .highlighter || tool == .mosaic), activeDraw?.points.last != point {
            activeDraw?.points.append(point)
        }
        updateDraft(to: point, modifiers: modifiers, settings: settings)
    }

    public mutating func pointerUp(
        at rawPoint: Point2D,
        modifiers: PointerModifiers,
        settings: AppSettings,
        displayID: UInt32?,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate,
        clampRect: Rect2D? = nil
    ) -> [InteractionEffect] {
        let point: Point2D
        if let clampRect {
            point = Point2D(
                x: min(max(clampRect.minX, rawPoint.x), clampRect.maxX),
                y: min(max(clampRect.minY, rawPoint.y), clampRect.maxY)
            )
        } else {
            point = rawPoint
        }

        if let transform = activeTransform {
            activeTransform = nil
            switch transform {
            case .moving(let orig, _, let delta, let hasMoved, let fromTextTool):
                if hasMoved {
                    selectedItemID = orig.id
                    return [.moveExisting(id: orig.id, dx: delta.x, dy: delta.y, coalescingKey: nil)]
                } else if fromTextTool, case .text(let origin, let content, let fontSize) = orig.geometry {
                    return [.openTextEditor(TextEditorRequest(
                        origin: origin,
                        initialText: content,
                        fontSize: fontSize,
                        style: orig.style,
                        editingItem: orig
                    ))]
                }
                return []

            case .resizingHandle(let orig, _, let previewItem, let hasChanged):
                selectedItemID = orig.id
                if hasChanged && previewItem.geometry != orig.geometry {
                    return [.updateExisting(id: orig.id, item: previewItem, coalescingKey: nil)]
                }
                return []
            }
        }

        if isCommandSelecting, let start = commandDragStart {
            let rect = Rect2D(from: start, to: point)
            isCommandSelecting = false
            commandDragStart = nil
            selectionRect = nil
            hoveredItemID = nil
            if rect.width < 6 && rect.height < 6 {
                return [.eraseAt(point: point)]
            } else {
                return [.deleteIntersecting(rect: rect)]
            }
        }

        advanceDraft(to: point, modifiers: modifiers, settings: settings)
        guard let draft = draftItem else {
            activeDraw = nil
            return []
        }

        let shouldAutoErase: Bool
        if configuration.allowAutoEraseControlInvert {
            let controlHeld = modifiers.contains(.control)
            shouldAutoErase = controlHeld ? !settings.autoEraseEnabled : settings.autoEraseEnabled
        } else {
            shouldAutoErase = false
        }

        var finalItem = draft
        finalItem.createdAt = now
        finalItem.autoEraseDuration = shouldAutoErase ? settings.autoEraseDelaySeconds : nil
        finalItem.displayID = displayID

        draftItem = nil
        activeDraw = nil
        return [.commitNew(finalItem)]
    }

    public mutating func nudgeSelected(
        dx: Double,
        dy: Double,
        document: AnnotationDocument
    ) -> [InteractionEffect] {
        guard let selID = selectedItemID, document.item(id: selID) != nil else { return [] }
        return [.moveExisting(
            id: selID,
            dx: dx,
            dy: dy,
            coalescingKey: UndoCoalescingKey(itemID: selID, action: "nudge")
        )]
    }

    public mutating func deleteSelected() -> [InteractionEffect] {
        guard let selID = selectedItemID else { return [] }
        selectedItemID = nil
        hoveredHandle = nil
        isDeleteBadgeHovered = false
        return [.removeExisting(id: selID)]
    }

    /// Both canvases commit the same edit; region annotations never inherit desktop auto-erase.
    public func commitText(
        _ text: String,
        origin: Point2D,
        fontSize: Double,
        style: StrokeColorStyle,
        existing: AnnotationItem?,
        settings: AppSettings,
        displayID: UInt32?,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) -> [InteractionEffect] {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            return existing.map { [.removeExisting(id: $0.id)] } ?? []
        }
        let geometry = AnnotationGeometry.text(origin: origin, content: content, fontSize: fontSize)
        if var item = existing {
            item.geometry = geometry
            item.style = style
            item.createdAt = now
            return [.updateExisting(id: item.id, item: item, coalescingKey: nil)]
        }
        let autoErase = configuration.allowAutoEraseControlInvert && settings.autoEraseEnabled
        return [.commitNew(AnnotationItem(
            geometry: geometry, style: style, lineWidth: resolvedLineWidth(settings: settings),
            createdAt: now, autoEraseDuration: autoErase ? settings.autoEraseDelaySeconds : nil,
            displayID: displayID
        ))]
    }

    /// Applies live size/color updates to a selected annotation using explicit `isHighlighter` semantics.
    public static func applyingStyleUpdate(
        to existing: AnnotationItem,
        settings: AppSettings,
        colorStyle: StrokeColorStyle,
        updateSize: Bool,
        updateColor: Bool,
        configuration: InteractionConfiguration = .desktopDefault
    ) -> AnnotationItem {
        var updated = existing
        if updateSize {
            if updated.isHighlighter {
                updated.lineWidth = settings.highlighterWidth
            } else {
                switch updated.geometry {
                case .text(let origin, let content, _):
                    updated.geometry = .text(origin: origin, content: content, fontSize: settings.textFontSize)
                    updated.lineWidth = settings.strokeWidth
                case .highlighter:
                    updated.lineWidth = settings.highlighterWidth
                case .mosaicStroke(let pts, _):
                    let pixelSize = configuration.overrideMosaicPixelSize ?? max(8.0, min(22.0, round(settings.strokeWidth * 2.2)))
                    updated.geometry = .mosaicStroke(points: pts, pixelSize: pixelSize)
                    updated.lineWidth = configuration.overrideMosaicBrushWidth ?? settings.highlighterWidth
                case .mosaicRect(let rect, _):
                    let pixelSize = configuration.overrideMosaicPixelSize ?? max(8.0, min(22.0, round(settings.strokeWidth * 2.2)))
                    updated.geometry = .mosaicRect(rect: rect, pixelSize: pixelSize)
                case .blurRect(let rect, let radius):
                    updated.geometry = .blurRect(rect: rect, radius: radius)
                case .numberedBubble:
                    updated.lineWidth = settings.strokeWidth
                case .freehand, .line, .arrow, .rectangle, .circle:
                    updated.lineWidth = settings.strokeWidth
                }
            }
        }
        if updateColor {
            updated.style = colorStyle
        }
        return updated
    }

    private func resolvedLineWidth(settings: AppSettings) -> Double {
        configuration.overrideLineWidth ?? settings.strokeWidth
    }

    private func resolvedHighlighterWidth(settings: AppSettings) -> Double {
        configuration.overrideHighlighterWidth ?? settings.highlighterWidth
    }

    private func resolvedMosaicPixelSize(settings: AppSettings) -> Double {
        configuration.overrideMosaicPixelSize ?? max(8.0, min(22.0, round(settings.strokeWidth * 2.2)))
    }

    private func resolvedMosaicBrushWidth(settings: AppSettings) -> Double {
        configuration.overrideMosaicBrushWidth ?? settings.highlighterWidth
    }

    private mutating func updateDraft(
        to current: Point2D,
        modifiers: PointerModifiers,
        settings: AppSettings
    ) {
        guard let draw = activeDraw else { return }
        let start = draw.start
        let shift = modifiers.contains(.shift)
        let option = modifiers.contains(.option)
        let lw = resolvedLineWidth(settings: settings)
        let hw = resolvedHighlighterWidth(settings: settings)

        switch draw.tool {
        case .freehand:
            if shift {
                let end = GeometryEngine.snapLine(from: start, to: current)
                draftItem = AnnotationItem(
                    geometry: .line(start: start, end: end),
                    style: draw.style,
                    lineWidth: lw,
                    opacity: 1.0,
                    isHighlighter: false
                )
            } else {
                draftItem = AnnotationItem(
                    geometry: .freehand(draw.points),
                    style: draw.style,
                    lineWidth: lw,
                    opacity: 1.0,
                    isHighlighter: false
                )
            }

        case .highlighter:
            if shift {
                let end = GeometryEngine.snapLine(from: start, to: current)
                draftItem = AnnotationItem(
                    geometry: .line(start: start, end: end),
                    style: draw.style,
                    lineWidth: hw,
                    opacity: settings.highlighterOpacity,
                    isHighlighter: true
                )
            } else {
                draftItem = AnnotationItem(
                    geometry: .highlighter(draw.points),
                    style: draw.style,
                    lineWidth: hw,
                    opacity: settings.highlighterOpacity,
                    isHighlighter: true
                )
            }

        case .line:
            let end = shift ? GeometryEngine.snapLine(from: start, to: current) : current
            draftItem = AnnotationItem(
                geometry: .line(start: start, end: end),
                style: draw.style,
                lineWidth: lw,
                opacity: 1.0,
                isHighlighter: false
            )

        case .arrow:
            let end = shift ? GeometryEngine.snapLine(from: start, to: current) : current
            draftItem = AnnotationItem(
                geometry: .arrow(start: start, end: end),
                style: draw.style,
                lineWidth: lw,
                opacity: 1.0,
                isHighlighter: false
            )

        case .rectangle:
            let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
            draftItem = AnnotationItem(
                geometry: .rectangle(rect: rect, filled: option),
                style: draw.style,
                lineWidth: lw,
                opacity: 1.0,
                isHighlighter: false
            )

        case .circle:
            let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
            draftItem = AnnotationItem(
                geometry: .circle(rect: rect, filled: option),
                style: draw.style,
                lineWidth: lw,
                opacity: 1.0,
                isHighlighter: false
            )

        case .mosaic:
            let pixelSize = resolvedMosaicPixelSize(settings: settings)
            if configuration.mosaicBlockMode || option {
                let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
                draftItem = AnnotationItem(
                    geometry: .mosaicRect(rect: rect, pixelSize: pixelSize),
                    style: draw.style,
                    lineWidth: lw,
                    opacity: 1.0,
                    isHighlighter: false
                )
            } else {
                draftItem = AnnotationItem(
                    geometry: .mosaicStroke(points: draw.points, pixelSize: pixelSize),
                    style: draw.style,
                    lineWidth: resolvedMosaicBrushWidth(settings: settings),
                    opacity: 1.0,
                    isHighlighter: false
                )
            }

        case .gaussianBlur:
            let rect = shift ? GeometryEngine.constrainedSquareRect(from: start, to: current) : Rect2D(from: start, to: current)
            let radius = max(6.0, min(28.0, lw * 2.4))
            draftItem = AnnotationItem(
                geometry: .blurRect(rect: rect, radius: radius),
                style: draw.style,
                lineWidth: lw,
                opacity: 1.0,
                isHighlighter: false
            )

        case .select, .text, .eraser, .numberedBubble:
            break
        }
    }
}
