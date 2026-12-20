import CoreGraphics
import Foundation
import Testing
@testable import ScreenMarkCore

@Suite("P1 Core Architecture, Interaction Session, Handles, Schema & Performance Suite")
struct P1CoreTests {
    // MARK: - Unified AnnotationInteractionSession & TransformHandles

    @Test("AnnotationInteractionSession drafts freehand, Shift-snapped highlighter, Option-filled shapes, and mosaic modes")
    func interactionSessionDraftingAndExplicitHighlighterSemantics() {
        var session = AnnotationInteractionSession(configuration: .desktopDefault)
        var settings = AppSettings()
        settings.strokeWidth = 5.0
        settings.highlighterWidth = 26.0
        settings.highlighterOpacity = 0.40
        let doc = AnnotationDocument()

        // 1. Shift + Highlighter produces a straight .line with explicit isHighlighter == true
        _ = session.pointerDown(
            at: Point2D(x: 100, y: 100),
            clickCount: 1,
            modifiers: [.shift],
            activeTool: .highlighter,
            document: doc,
            settings: settings,
            nextStyle: { .solid(.presentifyYellow) },
            displayID: 1
        )
        _ = session.pointerDragged(
            to: Point2D(x: 240, y: 108),
            modifiers: [.shift],
            activeTool: .highlighter,
            settings: settings
        )
        let effects = session.pointerUp(
            at: Point2D(x: 240, y: 108),
            modifiers: [.shift],
            settings: settings,
            displayID: 1,
            now: 1000
        )
        guard case .commitNew(let straightHighlighter)? = effects.first else {
            Issue.record("Expected commitNew effect for Shift+Highlighter")
            return
        }
        #expect(straightHighlighter.isHighlighter == true)
        #expect(abs(straightHighlighter.lineWidth - 26.0) < 0.001)
        if case .line(let s, let e) = straightHighlighter.geometry {
            #expect(abs(s.y - e.y) < 0.01)
        } else {
            Issue.record("Expected snapped straight line for Shift+Highlighter")
        }

        // Applying live style update scales highlighterWidth (not strokeWidth) using isHighlighter
        var bigger = settings
        bigger.strokeWidth = 9.0
        bigger.highlighterWidth = 42.0
        let resized = AnnotationInteractionSession.applyingStyleUpdate(
            to: straightHighlighter,
            settings: bigger,
            colorStyle: .solid(.presentifyGreen),
            updateSize: true,
            updateColor: true
        )
        #expect(abs(resized.lineWidth - 42.0) < 0.001)
        #expect(resized.style == .solid(.presentifyGreen))

        // 2. Option + Rectangle produces filled rectangle
        _ = session.pointerDown(
            at: Point2D(x: 20, y: 20),
            clickCount: 1,
            modifiers: [.option],
            activeTool: .rectangle,
            document: doc,
            settings: settings,
            nextStyle: { .solid(.presentifyBlue) },
            displayID: 1
        )
        _ = session.pointerDragged(
            to: Point2D(x: 120, y: 80),
            modifiers: [.option],
            activeTool: .rectangle,
            settings: settings
        )
        let rectEffects = session.pointerUp(
            at: Point2D(x: 120, y: 80),
            modifiers: [.option],
            settings: settings,
            displayID: 1,
            now: 1001
        )
        guard case .commitNew(let filledRect)? = rectEffects.first,
              case .rectangle(_, let filled) = filledRect.geometry else {
            Issue.record("Expected filled rectangle commit")
            return
        }
        #expect(filled == true)
        #expect(filledRect.isHighlighter == false)

        // 3. Region-style configuration with mosaicBlockMode + overrideMosaicPixelSize + clampRect
        var regionConfig = InteractionConfiguration.regionCaptureDefault
        regionConfig.mosaicBlockMode = true
        regionConfig.overrideMosaicPixelSize = 18.0
        var regionSession = AnnotationInteractionSession(configuration: regionConfig)
        let clamp = Rect2D(x: 50, y: 50, width: 200, height: 150)

        let downEffects = regionSession.pointerDown(
            at: Point2D(x: 60, y: 60),
            clickCount: 1,
            modifiers: [],
            activeTool: .mosaic,
            document: doc,
            settings: settings,
            nextStyle: { .solid(.presentifyBlack) },
            displayID: nil
        )
        #expect(downEffects == [.requestMosaicPrewarm(pixelSize: 18.0)])
        _ = regionSession.pointerDragged(
            to: Point2D(x: 500, y: 500), // intentionally outside clampRect
            modifiers: [],
            activeTool: .mosaic,
            settings: settings,
            clampRect: clamp
        )
        let mosaicUp = regionSession.pointerUp(
            at: Point2D(x: 500, y: 500),
            modifiers: [],
            settings: settings,
            displayID: nil,
            now: 1002,
            clampRect: clamp
        )
        guard case .commitNew(let mosaicBlock)? = mosaicUp.first,
              case .mosaicRect(let mRect, let px) = mosaicBlock.geometry else {
            Issue.record("Expected mosaicRect commit")
            return
        }
        #expect(abs(px - 18.0) < 0.001)
        #expect(mRect.maxX <= clamp.maxX + 0.01)
        #expect(mRect.maxY <= clamp.maxY + 0.01)
    }

    @Test("Interactive TransformHandles resize rectangles/circles/mosaic blocks and drag arrow/line endpoints with Shift lock")
    func interactiveTransformHandlesForShapesAndArrows() {
        var doc = AnnotationDocument()
        let arrow = AnnotationItem(
            geometry: .arrow(start: Point2D(x: 100, y: 100), end: Point2D(x: 200, y: 100)),
            style: .solid(.presentifyRed),
            lineWidth: 5,
            displayID: 1
        )
        let box = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 300, y: 200, width: 100, height: 60), filled: false),
            style: .solid(.presentifyBlue),
            lineWidth: 4,
            displayID: 1
        )
        let freehand = AnnotationItem(
            geometry: .freehand([Point2D(x: 10, y: 10), Point2D(x: 40, y: 40)]),
            style: .solid(.presentifyGreen),
            lineWidth: 4,
            displayID: 1
        )
        doc.append(arrow)
        doc.append(box)
        doc.append(freehand)

        // Exact handle counts per geometry type
        #expect(GeometryEngine.visibleTransformHandles(for: arrow).map(\.handle) == [.startPoint, .endPoint])
        #expect(GeometryEngine.visibleTransformHandles(for: box).count == 4)
        #expect(GeometryEngine.visibleTransformHandles(for: freehand).isEmpty)

        // Dragging arrow's .endPoint with Shift snaps to 45° diagonal
        var session = AnnotationInteractionSession(configuration: .desktopDefault)
        session.selectedItemID = arrow.id

        _ = session.pointerDown(
            at: Point2D(x: 200, y: 100),
            clickCount: 1,
            modifiers: [],
            activeTool: .select,
            document: doc,
            settings: AppSettings(),
            nextStyle: { .solid(.presentifyRed) },
            displayID: 1
        )
        _ = session.pointerDragged(
            to: Point2D(x: 200, y: 192),
            modifiers: [.shift],
            activeTool: .select,
            settings: AppSettings()
        )
        let arrowUp = session.pointerUp(
            at: Point2D(x: 200, y: 192),
            modifiers: [.shift],
            settings: AppSettings(),
            displayID: 1
        )
        guard case .updateExisting(let updatedID, let updatedArrow, _)? = arrowUp.first,
              case .arrow(let newStart, let newEnd) = updatedArrow.geometry else {
            Issue.record("Expected updateExisting effect after dragging arrow endpoint")
            return
        }
        #expect(updatedID == arrow.id)
        #expect(newStart == Point2D(x: 100, y: 100))
        #expect(abs((newEnd.x - newStart.x) - (newEnd.y - newStart.y)) < 0.01)

        // Dragging box's .topRight handle with Shift enforces 1:1 square resize
        session.selectedItemID = box.id
        _ = session.pointerDown(
            at: Point2D(x: 400, y: 260),
            clickCount: 1,
            modifiers: [],
            activeTool: .select,
            document: doc,
            settings: AppSettings(),
            nextStyle: { .solid(.presentifyBlue) },
            displayID: 1
        )
        _ = session.pointerDragged(
            to: Point2D(x: 480, y: 290),
            modifiers: [.shift],
            activeTool: .select,
            settings: AppSettings()
        )
        let boxUp = session.pointerUp(
            at: Point2D(x: 480, y: 290),
            modifiers: [.shift],
            settings: AppSettings(),
            displayID: 1
        )
        guard case .updateExisting(let boxID, let updatedBox, _)? = boxUp.first,
              case .rectangle(let resizedRect, _) = updatedBox.geometry else {
            Issue.record("Expected updateExisting effect after dragging rectangle corner handle")
            return
        }
        #expect(boxID == box.id)
        #expect(abs(resizedRect.width - 180) < 0.01)
        #expect(abs(resizedRect.height - 180) < 0.01)

        // Edge handle resize moves only the targeted edge
        let edgeResized = GeometryEngine.applyingTransformHandle(
            .right,
            to: box.geometry,
            currentPoint: Point2D(x: 450, y: 230),
            preserveAspectOrSnap: false
        )
        if case .rectangle(let r, _) = edgeResized {
            #expect(abs(r.minX - 300) < 0.01)
            #expect(abs(r.maxX - 450) < 0.01)
            #expect(abs(r.height - 60) < 0.01)
        } else {
            Issue.record("Expected rectangle after right edge resize")
        }
    }

    @Test("AnnotationDocument coalesces rapid nudges within 350ms into a single undo transaction")
    func undoTransactionCoalescing() {
        var doc = AnnotationDocument()
        let item = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 100, y: 100, width: 80, height: 50), filled: false),
            style: .solid(.presentifyRed),
            lineWidth: 4
        )
        doc.append(item)
        #expect(doc.undoCount == 1)

        let key = UndoCoalescingKey(itemID: item.id, action: "nudge")
        // 5 rapid nudges spaced 80ms apart -> MUST coalesce into ONE undo step!
        for step in 0..<5 {
            _ = doc.moveItem(id: item.id, dx: 2.0, dy: 0.0, coalescingKey: key, timestamp: 100.0 + Double(step) * 0.08)
        }
        #expect(doc.undoCount == 2)
        if case .rectangle(let r, _) = doc.item(id: item.id)?.geometry {
            #expect(abs(r.x - 110.0) < 0.001)
        }

        // Another nudge 1.0s later (> 350ms window) creates a fresh undo step
        _ = doc.moveItem(id: item.id, dx: 0.0, dy: 10.0, coalescingKey: key, timestamp: 102.0)
        #expect(doc.undoCount == 3)

        // First undo reverts only the delayed vertical nudge
        let undidVertical = doc.undo()
        #expect(undidVertical)
        if case .rectangle(let r, _) = doc.item(id: item.id)?.geometry {
            #expect(abs(r.x - 110.0) < 0.001)
            #expect(abs(r.y - 100.0) < 0.001)
        }

        // Second undo reverts ALL 5 rapid horizontal nudges in one step
        let undidHorizontal = doc.undo()
        #expect(undidHorizontal)
        if case .rectangle(let r, _) = doc.item(id: item.id)?.geometry {
            #expect(abs(r.x - 100.0) < 0.001)
            #expect(abs(r.y - 100.0) < 0.001)
        }
    }

    @Test("AnnotationInteractionSession respects restricted tool capabilities")
    func restrictedAllowedToolsCapability() {
        var config = InteractionConfiguration.desktopDefault
        config.allowedTools = [.rectangle, .arrow]
        var session = AnnotationInteractionSession(configuration: config)
        let doc = AnnotationDocument()

        let effects = session.pointerDown(
            at: Point2D(x: 50, y: 50),
            clickCount: 1,
            modifiers: [],
            activeTool: .text, // disallowed
            document: doc,
            settings: AppSettings(),
            nextStyle: { .solid(.presentifyRed) },
            displayID: 1
        )
        #expect(effects.isEmpty)
        #expect(session.draftItem == nil)

        let drag = session.pointerDragged(to: Point2D(x: 4, y: 8), modifiers: [], activeTool: .eraser, settings: AppSettings())
        #expect(drag.isEmpty)
    }

    @Test("Desktop and region text share commit, edit and blank deletion semantics")
    func sharedTextCommit() throws {
        let settings = AppSettings(autoEraseEnabled: true)
        let point = Point2D(x: 100, y: 60)
        for config in [InteractionConfiguration.desktopDefault, .regionCaptureDefault] {
            let session = AnnotationInteractionSession(configuration: config)
            let result = session.commitText(
                " 标注\nNote ", origin: point, fontSize: 22, style: .solid(.presentifyRed),
                existing: nil, settings: settings, displayID: 2, now: 42
            )
            guard case .commitNew(let item) = try #require(result.first) else {
                Issue.record("Expected new text")
                return
            }
            #expect(item.geometry == .text(origin: point, content: "标注\nNote", fontSize: 22))
            #expect(item.autoEraseDuration == (config == .desktopDefault ? settings.autoEraseDelaySeconds : nil))
            let edit = session.commitText(
                "改", origin: point, fontSize: 30, style: .solid(.presentifyBlue),
                existing: item, settings: settings, displayID: nil, now: 45
            )
            guard case .updateExisting(let id, let edited, _) = try #require(edit.first) else {
                Issue.record("Expected in-place text edit")
                return
            }
            #expect(id == item.id && edited.id == item.id && edited.displayID == 2)
            #expect(edited.createdAt == 45 && edited.style == .solid(.presentifyBlue))
            let deletion = session.commitText(
                " \n ", origin: point, fontSize: 30, style: edited.style,
                existing: edited, settings: settings, displayID: nil
            )
            #expect(deletion == [.removeExisting(id: item.id)])
        }
    }

    @Test("Circle and mosaic resize handles stay distinct from the delete badge")
    func separateResizeAndDeleteTargets() {
        let rect = Rect2D(x: 50, y: 50, width: 120, height: 80)
        for geometry in [AnnotationGeometry.circle(rect: rect, filled: true), .mosaicRect(rect: rect, pixelSize: 12)] {
            let item = AnnotationItem(geometry: geometry, style: .solid(.presentifyRed), lineWidth: 3)
            let badge = GeometryEngine.selectionDeleteButtonRect(for: item)
            let corner = Point2D(x: rect.maxX + 3, y: rect.maxY + 3)
            #expect(!GeometryEngine.hitTestDeleteBadge(for: item, at: corner))
            #expect(GeometryEngine.hitTestTransformHandle(for: item, at: corner) == .topRight)
            #expect(GeometryEngine.hitTestDeleteBadge(for: item, at: Point2D(x: badge.midX, y: badge.midY)))
            let resized = GeometryEngine.applyingTransformHandle(
                .topRight, to: geometry, currentPoint: Point2D(x: 190, y: 180), preserveAspectOrSnap: true
            )
            let expected = Rect2D(x: 50, y: 50, width: 140, height: 140)
            #expect(resized == (item.geometry == .circle(rect: rect, filled: true)
                ? .circle(rect: expected, filled: true) : .mosaicRect(rect: expected, pixelSize: 12)))
        }
    }

    @Test("Transactions separate different actions, IDs, undo branches and backward timestamps")
    func undoBoundaries() {
        var doc = AnnotationDocument()
        let a = AnnotationItem(geometry: .freehand([]), style: .solid(.presentifyRed), lineWidth: 2)
        let b = AnnotationItem(geometry: .freehand([]), style: .solid(.presentifyBlue), lineWidth: 2)
        doc.append(a)
        doc.append(b)
        let key = UndoCoalescingKey(itemID: a.id, action: "size")
        var changed = a
        changed.lineWidth = 5
        doc.updateItem(id: a.id, newItem: changed, coalescingKey: key, timestamp: 1)
        changed.lineWidth = 6
        doc.updateItem(id: a.id, newItem: changed, coalescingKey: key, timestamp: 1.1)
        #expect(doc.undoCount == 3)
        doc.updateItem(id: a.id, newItem: b, coalescingKey: key, timestamp: 1.2)
        #expect(doc.item(id: a.id) == changed)
        let nudge = UndoCoalescingKey(itemID: a.id, action: "nudge")
        doc.moveItem(id: a.id, dx: 1, dy: 0, coalescingKey: nudge, timestamp: 1.2)
        doc.moveItem(id: a.id, dx: 1, dy: 0, coalescingKey: nudge, timestamp: 1.1)
        doc.moveItem(id: b.id, dx: 1, dy: 0, coalescingKey: nudge, timestamp: 1.2)
        #expect(doc.undoCount == 6)
        doc.undo()
        doc.moveItem(id: a.id, dx: 1, dy: 0, coalescingKey: nudge, timestamp: 1.25)
        #expect(!doc.canRedo && doc.undoCount == 6)
    }

    // MARK: - AppSettings Schema Versioning & Fault-Tolerant Decoding

    @Test("AppSettings migrates v1.0.0 legacy keys and survives individual corrupt or missing fields without losing user config")
    func settingsSchemaMigrationAndFaultTolerance() throws {
        // 1. Legacy v1.0.0 JSON with *Storage keys and no schemaVersion
        var base = AppSettings()
        base.strokeWidth = 11.5
        base.spotlightRadius = 210.0
        base.shortcuts[.toggleAnnotate] = KeyCombo(keyCode: 122, modifiers: [.command]) // ⌘F1
        let rawObj = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(base)) as? [String: Any]
        var legacy = try #require(rawObj)
        legacy.removeValue(forKey: "schemaVersion")
        legacy.removeValue(forKey: "language")
        legacy.removeValue(forKey: "autoFinishAnnotationAfterRegionCapture")
        legacy["languageStorage"] = "zh-Hans"
        legacy["autoFinishAnnotationAfterRegionCaptureStorage"] = true

        let migrated = try JSONDecoder().decode(AppSettings.self, from: try JSONSerialization.data(withJSONObject: legacy))
        #expect(migrated.schemaVersion == AppSettings.currentSchemaVersion)
        #expect(migrated.language == .simplifiedChinese)
        #expect(migrated.autoFinishAnnotationAfterRegionCapture == true)
        #expect(abs(migrated.strokeWidth - 11.5) < 0.001)
        #expect(abs(migrated.spotlightRadius - 210.0) < 0.001)
        #expect(migrated.shortcut(for: .toggleAnnotate) == KeyCombo(keyCode: 122, modifiers: [.command]))

        // 2. Corrupt individual fields MUST fall back to defaults without wiping valid fields!
        var corrupt = legacy
        corrupt["strokeWidth"] = "not-a-number"
        corrupt["defaultTool"] = "nonexistentFutureTool"
        corrupt["whiteboardTheme"] = 42
        corrupt["favoriteColors"] = [] // empty array must recover default palette
        var pairs = try #require(legacy["shortcuts"] as? [Any])
        pairs.insert(contentsOf: ["unknownAction", 42, "toggleZoom", false] as [Any], at: 0)
        corrupt["shortcuts"] = pairs

        let recovered = try JSONDecoder().decode(AppSettings.self, from: try JSONSerialization.data(withJSONObject: corrupt))
        let defaults = AppSettings()
        #expect(recovered.strokeWidth == defaults.strokeWidth)
        #expect(recovered.defaultTool == defaults.defaultTool)
        #expect(recovered.whiteboardTheme == defaults.whiteboardTheme)
        #expect(recovered.favoriteColors == RGBAColor.defaultFavoriteColors)
        // Valid custom fields MUST remain intact!
        #expect(recovered.language == .simplifiedChinese)
        #expect(abs(recovered.spotlightRadius - 210.0) < 0.001)
        #expect(recovered.shortcut(for: .toggleAnnotate) == KeyCombo(keyCode: 122, modifiers: [.command]))
        let rewritten = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recovered)) as? [String: Any]
        #expect(rewritten?["schemaVersion"] as? Int == AppSettings.currentSchemaVersion)
        #expect(rewritten?["languageStorage"] == nil && rewritten?["autoFinishAnnotationAfterRegionCaptureStorage"] == nil)
    }

    // MARK: - Multiline Text & Mixed-DPI / Multi-Monitor Geometry

    @Test("Multiline text bounding boxes and hit-testing handle empty lines, CJK+Latin mix, and long lines")
    func multilineTextGeometryAndHitTest() {
        let content = "Line 1 Header\n\n中英混排 Third Line with Extra Length 12345"
        let textItem = AnnotationItem(
            geometry: .text(origin: Point2D(x: 80, y: 300), content: content, fontSize: 26),
            style: .solid(.presentifyRed),
            lineWidth: 4,
            displayID: 1
        )
        let box = GeometryEngine.boundingBox(of: textItem)
        #expect(box.width > 240)
        #expect(box.height > 90)
        // Top line hit
        #expect(GeometryEngine.hitTest(item: textItem, at: Point2D(x: 110, y: 306)))
        // Third line hit (2 * lineHeight below origin.y)
        let thirdLineY = 300.0 - 2.0 * (26.0 * 1.28)
        #expect(GeometryEngine.hitTest(item: textItem, at: Point2D(x: 260, y: thirdLineY + 6)))
        // Far outside misses
        #expect(!GeometryEngine.hitTest(item: textItem, at: Point2D(x: 80, y: 50)))
    }

    @Test("Region selection pans during creation, clamps resize and movement, and rejects tiny crops")
    func regionSelectionGestures() {
        var selection = RegionSelectionSession()
        let bounds = Rect2D(x: 0, y: 0, width: 200, height: 150)
        selection.begin(at: Point2D(x: 20, y: 20))
        selection.update(to: Point2D(x: 100, y: 60), in: bounds)
        selection.isSpaceHeld = true
        selection.update(to: Point2D(x: 120, y: 80), in: bounds)
        selection.endDrag()
        #expect(selection.rect == Rect2D(x: 40, y: 40, width: 80, height: 40))
        #expect(selection.isAdjusting && !selection.isSpaceHeld)
        #expect(selection.handle(at: Point2D(x: 120, y: 80)) == .topRight)
        selection.beginResize(.topRight)
        selection.update(to: Point2D(x: 300, y: 500), in: bounds)
        selection.endDrag()
        #expect(selection.rect == Rect2D(x: 40, y: 40, width: 160, height: 110))
        selection.beginMove(at: Point2D(x: 60, y: 60))
        selection.update(to: Point2D(x: -100, y: -100), in: bounds)
        selection.endDrag()
        selection.nudge(dx: -10, dy: 12, in: bounds)
        #expect(selection.rect == Rect2D(x: 0, y: 12, width: 160, height: 110))
        selection.begin(at: Point2D(x: 40, y: 40))
        selection.endDrag()
        #expect(selection.rect == nil && !selection.isAdjusting)
    }

    @Test("Mixed DPI (1x + 2x) pixelCropRect and negative-origin multi-monitor clampRect work accurately")
    func mixedDPIAndNegativeOriginMultiMonitorGeometry() {
        // 1x external monitor (1920x1080)
        let crop1x = GeometryEngine.pixelCropRect(
            forAppKitRect: Rect2D(x: 100, y: 200, width: 300, height: 150),
            inScreenSize: CGSize(width: 1920, height: 1080),
            scale: 1.0
        )
        #expect(abs(crop1x.origin.x - 100) < 0.01)
        #expect(abs(crop1x.origin.y - 730) < 0.01) // 1080 - (200 + 150)
        #expect(abs(crop1x.width - 300) < 0.01)
        #expect(abs(crop1x.height - 150) < 0.01)

        // 2x Retina built-in display (1512x982)
        let crop2x = GeometryEngine.pixelCropRect(
            forAppKitRect: Rect2D(x: 50, y: 100, width: 200, height: 100),
            inScreenSize: CGSize(width: 1512, height: 982),
            scale: 2.0
        )
        #expect(abs(crop2x.origin.x - 100) < 0.01)
        #expect(abs(crop2x.origin.y - (982 - 200) * 2) < 0.01)
        #expect(abs(crop2x.width - 400) < 0.01)
        #expect(abs(crop2x.height - 200) < 0.01)

        // Secondary display positioned ABOVE main display (y >= 900) and LEFT of main (x < 0)
        let mainDisplay = Rect2D(x: 0, y: 0, width: 1440, height: 875)
        let aboveDisplay = Rect2D(x: -240, y: 900, width: 1920, height: 1055)
        let toolbarOnAbove = Rect2D(x: -100, y: 1850, width: 1020, height: 104)
        let clampedAbove = GeometryEngine.clampRect(toolbarOnAbove, intoVisibleFrames: [mainDisplay, aboveDisplay], margin: 8)
        #expect(clampedAbove.minX >= aboveDisplay.minX + 8)
        #expect(clampedAbove.maxY <= aboveDisplay.maxY - 8)
    }

    // MARK: - Declarative Overlay Visibility State Machine

    @Test("Declarative PresentationCoordinatorState transitions cleanly through region capture, cancel, and auto-finish")
    func declarativeOverlayVisibilityTransitions() {
        var state = PresentationCoordinatorState()
        var settings = AppSettings()
        settings.autoFinishAnnotationAfterRegionCapture = false

        // Idle
        #expect(!state.overlayVisibility.showAnnotationCanvas)
        #expect(!state.overlayVisibility.showFloatingToolbar)
        #expect(!state.overlayVisibility.interceptGlobalEscape)

        // Annotating with toolbar and cheatsheet visible
        state.toggleAnnotation(showControls: true, settings: settings)
        state.isShortcutsCheatsheetVisible = true
        state.isInteractivePassThrough = true
        #expect(state.overlayVisibility.showAnnotationCanvas)
        #expect(state.overlayVisibility.showFloatingToolbar)
        #expect(state.overlayVisibility.showShortcutsCheatsheet)
        #expect(state.overlayVisibility.interceptGlobalEscape)

        // Entering region capture declaratively suppresses toolbar, cheatsheet, and global Esc
        _ = state.beginRegionCapture()
        #expect(state.isRegionCaptureActive)
        #expect(!state.overlayVisibility.showFloatingToolbar)
        #expect(!state.overlayVisibility.showShortcutsCheatsheet)
        #expect(!state.overlayVisibility.interceptGlobalEscape)
        #expect(!state.overlayVisibility.captureMouseForAnnotation)

        // Cancelling (or save error) automatically restores every suppressed overlay!
        _ = state.cancelRegionCapture()
        #expect(!state.isRegionCaptureActive)
        #expect(state.overlayVisibility.showFloatingToolbar)
        #expect(state.overlayVisibility.showShortcutsCheatsheet)
        #expect(state.overlayVisibility.interceptGlobalEscape)

        // Finishing with autoFinishAnnotationAfterRegionCapture == true clears canvas & exits annotation
        state.screenDocument.append(AnnotationItem(
            geometry: .line(start: Point2D(x: 0, y: 0), end: Point2D(x: 10, y: 10)),
            style: .solid(.presentifyRed),
            lineWidth: 4
        ))
        settings.autoFinishAnnotationAfterRegionCapture = true
        _ = state.beginRegionCapture()
        _ = state.finishRegionCapture(settings: settings)
        #expect(!state.isAnnotating)
        #expect(state.screenDocument.isEmpty)
        #expect(!state.overlayVisibility.showFloatingToolbar)
        #expect(!state.overlayVisibility.showAnnotationCanvas)
    }

    // MARK: - Performance Sanity Benchmark (200+ Freehand Paths)

    @Test("Hit-testing and offscreen rendering 220 freehand paths (500 pts each) completes well within performance budget")
    func heavyFreehandPerformanceSanity() throws {
        var doc = AnnotationDocument()
        for idx in 0..<220 {
            let yBase = Double((idx % 20) * 24 + 20)
            let xOffset = Double((idx / 20) * 60)
            var pts: [Point2D] = []
            pts.reserveCapacity(500)
            for p in 0..<500 {
                let x = xOffset + Double(p) * 1.4
                let y = yBase + sin(Double(p) * 0.1) * 6.0
                pts.append(Point2D(x: x, y: y))
            }
            doc.append(AnnotationItem(
                geometry: .freehand(pts),
                style: .solid(.presentifyBlue),
                lineWidth: 4.0,
                displayID: 1
            ))
        }

        let startTime = Date().timeIntervalSinceReferenceDate
        let hit = doc.hitItemID(at: Point2D(x: 350, y: 200), displayID: 1)
        #expect(hit != nil)

        guard let ctx = CGContext(
            data: nil,
            width: 960,
            height: 540,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Failed to allocate CGContext")
            return
        }
        AnnotationRenderer.renderAnnotations(
            in: ctx,
            items: doc.items,
            draftItem: nil,
            selectionRect: nil,
            settings: AppSettings(),
            now: Date().timeIntervalSinceReferenceDate
        )
        let img = ctx.makeImage()
        #expect(img != nil)

        let elapsed = Date().timeIntervalSinceReferenceDate - startTime
        #expect(elapsed < 5.0, "Heavy 220x500 freehand hitTest + render took \(elapsed)s")
    }
}
