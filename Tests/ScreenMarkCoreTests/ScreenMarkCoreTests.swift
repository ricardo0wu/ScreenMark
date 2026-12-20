import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ScreenMarkCore

@Suite("ScreenMarkCore Unit & Visual Rendering Suite")
struct ScreenMarkCoreTests {
    // MARK: - Geometry Engine

    @Test("Shift snap aligns lines to 45-degree increments")
    func snapLineSnapsTo45DegreeIncrements() {
        let start = Point2D(x: 100, y: 100)
        let almostHorizontal = Point2D(x: 200, y: 108)
        let snappedH = GeometryEngine.snapLine(from: start, to: almostHorizontal)
        #expect(abs(snappedH.y - 100) < 0.01)
        #expect(snappedH.x > 195)

        let almostDiagonal = Point2D(x: 200, y: 192)
        let snappedD = GeometryEngine.snapLine(from: start, to: almostDiagonal)
        #expect(abs((snappedD.x - start.x) - (snappedD.y - start.y)) < 0.01)
    }

    @Test("Shift square/circle lock preserves 1:1 aspect ratio across quadrants")
    func constrainedSquareRectPreservesAspectAcrossQuadrants() {
        let start = Point2D(x: 200, y: 200)
        let rectBR = GeometryEngine.constrainedSquareRect(from: start, to: Point2D(x: 260, y: 220))
        #expect(abs(rectBR.width - 60) < 0.001)
        #expect(abs(rectBR.height - 60) < 0.001)

        let rectTL = GeometryEngine.constrainedSquareRect(from: start, to: Point2D(x: 170, y: 120))
        #expect(abs(rectTL.width - 80) < 0.001)
        #expect(abs(rectTL.height - 80) < 0.001)
        #expect(abs(rectTL.maxX - 200) < 0.001)
        #expect(abs(rectTL.maxY - 200) < 0.001)
    }

    @Test("Arrow geometry produces symmetric wings and shortened shaft")
    func arrowGeometryWingsAreSymmetric() {
        let start = Point2D(x: 0, y: 0)
        let end = Point2D(x: 100, y: 0)
        let geo = GeometryEngine.arrowGeometry(from: start, to: end, lineWidth: 5.0)
        #expect(geo.tip == end)
        #expect(geo.shaftEnd.x < end.x)
        #expect(abs(geo.leftWing.x - geo.rightWing.x) < 0.001)
        #expect(abs(geo.leftWing.y + geo.rightWing.y) < 0.001)
        #expect(abs(geo.leftWing.y) > 4.0)
    }

    @Test("Hit testing distinguishes hollow vs filled shapes and freehand paths")
    func hitTestCoversShapesAndFreehand() {
        let rectItem = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 50, y: 50, width: 100, height: 80), filled: false),
            style: .solid(.presentifyRed),
            lineWidth: 4
        )
        #expect(GeometryEngine.hitTest(item: rectItem, at: Point2D(x: 50, y: 90)))
        #expect(!GeometryEngine.hitTest(item: rectItem, at: Point2D(x: 100, y: 90)))

        let filledRect = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 50, y: 50, width: 100, height: 80), filled: true),
            style: .solid(.presentifyBlue),
            lineWidth: 4
        )
        #expect(GeometryEngine.hitTest(item: filledRect, at: Point2D(x: 100, y: 90)))

        let stroke = AnnotationItem(
            geometry: .freehand([Point2D(x: 0, y: 0), Point2D(x: 50, y: 50), Point2D(x: 100, y: 50)]),
            style: .solid(.presentifyGreen),
            lineWidth: 6
        )
        #expect(GeometryEngine.hitTest(item: stroke, at: Point2D(x: 75, y: 52)))
        #expect(!GeometryEngine.hitTest(item: stroke, at: Point2D(x: 75, y: 95)))
    }

    // MARK: - Document State & Auto-Erase

    @Test("Undo, redo, erase-by-hit, and clear/restore work reliably")
    func undoRedoClearAndErase() {
        var doc = AnnotationDocument()
        let line1 = AnnotationItem(
            geometry: .line(start: Point2D(x: 10, y: 10), end: Point2D(x: 90, y: 10)),
            style: .solid(.presentifyRed),
            lineWidth: 5
        )
        let line2 = AnnotationItem(
            geometry: .line(start: Point2D(x: 10, y: 60), end: Point2D(x: 90, y: 60)),
            style: .solid(.presentifyBlue),
            lineWidth: 5
        )

        doc.append(line1)
        doc.append(line2)
        #expect(doc.items.count == 2)
        #expect(doc.canUndo)

        let didUndo1 = doc.undo()
        #expect(didUndo1)
        #expect(doc.items.count == 1)
        #expect(doc.canRedo)

        let didRedo = doc.redo()
        #expect(didRedo)
        #expect(doc.items.count == 2)

        let didErase = doc.eraseItem(at: Point2D(x: 50, y: 60))
        #expect(didErase)
        #expect(doc.items.count == 1)
        #expect(doc.items[0].id == line1.id)

        doc.clear()
        #expect(doc.isEmpty)
        let didUndoClear = doc.undo()
        #expect(didUndoClear)
        #expect(doc.items.count == 1)
    }

    @Test("Command-drag marquee deletion removes intersecting items")
    func marqueeDeleteRemovesIntersectingItems() {
        var doc = AnnotationDocument()
        doc.append(AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 10, y: 10, width: 30, height: 30), filled: true),
            style: .solid(.presentifyRed),
            lineWidth: 4
        ))
        doc.append(AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 300, y: 300, width: 30, height: 30), filled: true),
            style: .solid(.presentifyGreen),
            lineWidth: 4
        ))

        let removed = doc.deleteItems(intersecting: Rect2D(x: 0, y: 0, width: 60, height: 60))
        #expect(removed == 1)
        #expect(doc.items.count == 1)
    }

    @Test("Multi-monitor annotations stay isolated by displayID and support hover hit lookup")
    func multiMonitorIsolationAndHoverHit() {
        var doc = AnnotationDocument()
        let itemA = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 20, y: 20, width: 80, height: 60), filled: true),
            style: .solid(.presentifyRed),
            lineWidth: 4,
            displayID: 1
        )
        let itemB = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 20, y: 20, width: 80, height: 60), filled: true),
            style: .solid(.presentifyBlue),
            lineWidth: 4,
            displayID: 2
        )
        doc.append(itemA)
        doc.append(itemB)

        #expect(doc.items(forDisplay: 1).map(\.id) == [itemA.id])
        #expect(doc.items(forDisplay: 2).map(\.id) == [itemB.id])
        #expect(doc.hitItemID(at: Point2D(x: 50, y: 50), displayID: 1) == itemA.id)
        #expect(doc.hitItemID(at: Point2D(x: 50, y: 50), displayID: 2) == itemB.id)

        let erased = doc.eraseItem(at: Point2D(x: 50, y: 50), displayID: 1)
        #expect(erased)
        #expect(doc.items(forDisplay: 1).isEmpty)
        #expect(doc.items(forDisplay: 2).count == 1)
    }

    @Test("Placed Chinese and English text annotations can be hit-tested, edited in-place, undone, and removed")
    func placedTextHitTestEditAndUndo() {
        var doc = AnnotationDocument()
        let textItem = AnnotationItem(
            geometry: .text(origin: Point2D(x: 100, y: 200), content: "你好世界测试文字", fontSize: 28),
            style: .solid(.presentifyRed),
            lineWidth: 5,
            displayID: 1
        )
        doc.append(textItem)

        // Clicking on the later half of CJK text (x = 280, y = 212) must hit accurately
        let hit = doc.hitTextItem(at: Point2D(x: 280, y: 212), displayID: 1)
        #expect(hit?.id == textItem.id)

        // Updating text in-place preserves ID and supports undo
        var edited = textItem
        edited.geometry = .text(origin: Point2D(x: 100, y: 200), content: "修改后的新文字", fontSize: 28)
        let didUpdate = doc.updateItem(id: textItem.id, newItem: edited)
        #expect(didUpdate)
        if case .text(_, let content, _) = doc.items[0].geometry {
            #expect(content == "修改后的新文字")
        } else {
            Issue.record("Expected updated text geometry")
        }

        let didUndoEdit = doc.undo()
        #expect(didUndoEdit)
        if case .text(_, let content, _) = doc.items[0].geometry {
            #expect(content == "你好世界测试文字")
        }

        let didRemove = doc.removeItem(id: textItem.id)
        #expect(didRemove)
        #expect(doc.isEmpty)
    }

    @Test("Moving text, shapes, arrows, and freehand annotations translates geometry and supports undo")
    func dragMoveAnnotationsAndUndo() {
        var doc = AnnotationDocument()
        let text = AnnotationItem(
            geometry: .text(origin: Point2D(x: 100, y: 150), content: "可拖拽文字", fontSize: 28),
            style: .solid(.presentifyRed),
            lineWidth: 4,
            displayID: 1
        )
        let rect = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 200, y: 200, width: 120, height: 80), filled: true),
            style: .solid(.presentifyBlue),
            lineWidth: 4,
            displayID: 1
        )
        let arrow = AnnotationItem(
            geometry: .arrow(start: Point2D(x: 10, y: 20), end: Point2D(x: 90, y: 80)),
            style: .solid(.presentifyGreen),
            lineWidth: 5,
            displayID: 1
        )
        doc.append(text)
        doc.append(rect)
        doc.append(arrow)

        let movedText = doc.moveItem(id: text.id, dx: 45, dy: -30)
        #expect(movedText)
        if case .text(let origin, let content, _) = doc.item(id: text.id)?.geometry {
            #expect(abs(origin.x - 145) < 0.001)
            #expect(abs(origin.y - 120) < 0.001)
            #expect(content == "可拖拽文字")
        } else {
            Issue.record("Expected moved text item")
        }

        let movedRect = doc.moveItem(id: rect.id, dx: -50, dy: 60)
        #expect(movedRect)
        if case .rectangle(let r, _) = doc.item(id: rect.id)?.geometry {
            #expect(abs(r.x - 150) < 0.001)
            #expect(abs(r.y - 260) < 0.001)
        } else {
            Issue.record("Expected moved rect item")
        }

        let movedArrow = doc.moveItem(id: arrow.id, dx: 25, dy: 15)
        #expect(movedArrow)
        if case .arrow(let s, let e) = doc.item(id: arrow.id)?.geometry {
            #expect(abs(s.x - 35) < 0.001 && abs(e.y - 95) < 0.001)
        } else {
            Issue.record("Expected moved arrow item")
        }

        // Undo reverts the last move cleanly
        let didUndo = doc.undo()
        #expect(didUndo)
        if case .arrow(let s, _) = doc.item(id: arrow.id)?.geometry {
            #expect(abs(s.x - 10) < 0.001)
        }

        // Top-right selection delete `×` badge aligns with selection box top-right corner
        let rectBox = GeometryEngine.boundingBox(of: doc.item(id: rect.id)!).expanded(by: 5)
        let badge = GeometryEngine.selectionDeleteButtonRect(for: doc.item(id: rect.id)!)
        #expect(abs(badge.midX - rectBox.maxX) < 0.01)
        #expect(abs(badge.midY - rectBox.maxY) < 0.01)
        #expect(badge.contains(Point2D(x: rectBox.maxX, y: rectBox.maxY)))
    }

    @Test("Closely spaced lines prefer the later-drawn line and allow edge-border dragging when selected")
    func closeLinesPreferLaterDrawnAndAllowEdgeDrag() {
        var doc = AnnotationDocument()
        let earlierLine = AnnotationItem(
            geometry: .line(start: Point2D(x: 100, y: 200), end: Point2D(x: 300, y: 200)),
            style: .solid(.presentifyRed),
            lineWidth: 3,
            displayID: 1
        )
        let laterLine = AnnotationItem(
            geometry: .line(start: Point2D(x: 100, y: 208), end: Point2D(x: 300, y: 208)),
            style: .solid(.presentifyBlue),
            lineWidth: 3,
            displayID: 1
        )
        doc.append(earlierLine)
        doc.append(laterLine)

        // Point between the two close lines must pick the later-drawn line
        let pickedInitial = doc.pickMovableItem(at: Point2D(x: 200, y: 204), displayID: 1, currentlySelectedID: nil)
        #expect(pickedInitial?.id == laterLine.id)

        // Once laterLine is selected, grabbing near its outer blue selection border edge still drags laterLine
        let laterBox = GeometryEngine.boundingBox(of: laterLine).expanded(by: 5)
        let edgePoint = Point2D(x: 200, y: laterBox.maxY + 4.0)
        let pickedByEdge = doc.pickMovableItem(at: edgePoint, displayID: 1, currentlySelectedID: laterLine.id)
        #expect(pickedByEdge?.id == laterLine.id)

        // Dragging freehand line translates all points cleanly
        let freehand = AnnotationItem(
            geometry: .freehand([Point2D(x: 50, y: 50), Point2D(x: 90, y: 70), Point2D(x: 140, y: 60)]),
            style: .solid(.presentifyGreen),
            lineWidth: 4,
            displayID: 1
        )
        doc.append(freehand)
        let grabbedNearEdge = doc.pickMovableItem(at: Point2D(x: 90, y: 82), displayID: 1, currentlySelectedID: nil)
        #expect(grabbedNearEdge?.id == freehand.id)
        let movedFreehand = doc.moveItem(id: freehand.id, dx: 30, dy: -20)
        #expect(movedFreehand)
        if case .freehand(let pts) = doc.item(id: freehand.id)?.geometry {
            #expect(abs(pts[0].x - 80) < 0.001 && abs(pts[0].y - 30) < 0.001)
        } else {
            Issue.record("Expected translated freehand stroke")
        }
    }

    @Test("Screenshot crop rect converts AppKit bottom-left points to CGImage top-left Retina pixels and renders overlay")
    func regionScreenshotCropMathAndOverlayRender() throws {
        let screenSize = CGSize(width: 1440, height: 900)
        // Region near top-left of screen in AppKit coordinates (y from bottom: 600..800 => top-left y: 100..300)
        let appKitSel = Rect2D(x: 100, y: 600, width: 400, height: 200)
        let cropPx = GeometryEngine.pixelCropRect(forAppKitRect: appKitSel, inScreenSize: screenSize, scale: 2.0)

        #expect(abs(cropPx.origin.x - 200) < 0.01)
        #expect(abs(cropPx.origin.y - 200) < 0.01) // (900 - 800) * 2
        #expect(abs(cropPx.width - 800) < 0.01)
        #expect(abs(cropPx.height - 400) < 0.01)

        // Default screenshot & restore shortcuts + workflow default (keep canvas intact after capture)
        let settings = AppSettings()
        #expect(settings.autoFinishAnnotationAfterRegionCapture == false)
        #expect(settings.shortcut(for: .captureFullScreen).displayString == "⌃⇧S")
        #expect(settings.shortcut(for: .captureRegion).displayString == "⌃⇧X")
        #expect(settings.shortcut(for: .restoreClosedPin).displayString == "⌃⇧R")

        // Render region screenshot overlay offscreen to verify visuals
        let ctx = try #require(makeBitmapContext(width: 960, height: 540))
        let bounds = CGRect(x: 0, y: 0, width: 960, height: 540)
        ctx.setFillColor(RGBAColor(hex: 0x1E293B).cgColor)
        ctx.fill(bounds)
        ctx.setFillColor(RGBAColor(hex: 0x38BDF8).cgColor)
        ctx.fill(CGRect(x: 240, y: 150, width: 460, height: 240))

        CanvasRenderer.renderRegionCaptureOverlay(
            in: ctx,
            bounds: bounds,
            selectionRect: Rect2D(x: 260, y: 160, width: 420, height: 210),
            scale: 2.0
        )
        let img = try #require(ctx.makeImage())
        let png = try encodePNG(img)
        #expect(png.count > 4_000)

        if let outDir = ProcessInfo.processInfo.environment["SCREENMARK_RENDER_OUT"] {
            let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try png.write(to: dirURL.appendingPathComponent("verify-region-capture.png"))
        }
    }

    @Test("Auto-erase fades alpha smoothly and prunes expired strokes")
    func autoEraseAlphaAndExpiration() {
        let t0: TimeInterval = 1000.0
        var doc = AnnotationDocument()
        let fading = AnnotationItem(
            geometry: .line(start: Point2D(x: 0, y: 0), end: Point2D(x: 100, y: 0)),
            style: .solid(.presentifyAmber),
            lineWidth: 5,
            opacity: 1.0,
            createdAt: t0,
            autoEraseDuration: 3.0
        )
        doc.append(fading)

        #expect(abs(fading.effectiveAlpha(at: t0 + 1.0) - 1.0) < 0.001)
        let midFade = fading.effectiveAlpha(at: t0 + 2.7)
        #expect(midFade > 0.0 && midFade < 1.0)
        #expect(abs(fading.effectiveAlpha(at: t0 + 3.1)) < 0.001)

        let prunedEarly = doc.pruneExpired(at: t0 + 2.5)
        #expect(prunedEarly == 0)
        let prunedExpired = doc.pruneExpired(at: t0 + 3.1)
        #expect(prunedExpired == 1)
        #expect(doc.isEmpty)
    }

    // MARK: - Coordinator & Settings

    @Test("Coordinator handles annotation, whiteboard isolation, pass-through, and live resizing")
    func coordinatorModesPassThroughAndResizing() {
        var settings = AppSettings()
        var state = PresentationCoordinatorState()

        state.toggleAnnotation(showControls: true, settings: settings)
        #expect(state.isAnnotating)
        #expect(state.shouldCaptureMouseForAnnotation)

        state.isTemporaryPassThroughHeld = true
        #expect(!state.shouldCaptureMouseForAnnotation)
        state.isTemporaryPassThroughHeld = false

        state.screenDocument.append(AnnotationItem(
            geometry: .line(start: Point2D(x: 0, y: 0), end: Point2D(x: 20, y: 20)),
            style: .solid(.presentifyRed),
            lineWidth: 4
        ))
        state.toggleWhiteboard(settings: settings)
        #expect(state.isWhiteboardActive)
        #expect(state.activeDocument.isEmpty)

        state.isSpotlightActive = true
        let oldRadius = settings.spotlightRadius
        state.adjustEffectSize(delta: 20, settings: &settings)
        #expect(abs(settings.spotlightRadius - (oldRadius + 20)) < 0.01)

        state.isZoomActive = true
        let oldLens = settings.zoomLensSize
        state.adjustEffectSize(delta: 20, settings: &settings)
        #expect(settings.zoomLensSize > oldLens)
    }

    @Test("Global Esc interception is only active during toggled pass-through in an annotation or whiteboard session")
    func globalEscapePassThroughStateTransitions() {
        let settings = AppSettings()
        var state = PresentationCoordinatorState()

        // Idle: never intercept Esc globally
        #expect(!state.shouldInterceptGlobalEscapeForPassThrough)

        // Start annotating (non-pass-through / drawing mode): local canvas handles Esc, no global intercept
        state.toggleAnnotation(showControls: true, settings: settings)
        #expect(state.shouldCaptureMouseForAnnotation)
        #expect(!state.shouldInterceptGlobalEscapeForPassThrough)

        // Temporary Fn hold does not arm the global Esc toggle
        state.isTemporaryPassThroughHeld = true
        #expect(state.effectivePassThrough)
        #expect(!state.shouldInterceptGlobalEscapeForPassThrough)
        state.isTemporaryPassThroughHeld = false

        // Toggle into pass-through mode: arm global Esc so pressing Esc again returns to drawing
        state.isInteractivePassThrough = true
        #expect(!state.shouldCaptureMouseForAnnotation)
        #expect(state.shouldInterceptGlobalEscapeForPassThrough)

        // Toggle back to non-pass-through drawing mode: disarm global Esc
        state.isInteractivePassThrough = false
        #expect(state.shouldCaptureMouseForAnnotation)
        #expect(!state.shouldInterceptGlobalEscapeForPassThrough)

        // Whiteboard + pass-through also arms global Esc
        state.toggleWhiteboard(settings: settings)
        #expect(!state.shouldInterceptGlobalEscapeForPassThrough)
        state.isInteractivePassThrough = true
        #expect(state.shouldInterceptGlobalEscapeForPassThrough)

        // Exiting annotation clears pass-through and disarms global Esc
        state.toggleAnnotation(showControls: false, settings: settings)
        #expect(!state.isAnnotating)
        #expect(!state.isWhiteboardActive)
        #expect(!state.isInteractivePassThrough)
        #expect(!state.shouldInterceptGlobalEscapeForPassThrough)
    }

    @Test("Settings serialize cleanly and match Presentify default shortcuts")
    func settingsCodableAndShortcutDisplay() throws {
        var settings = AppSettings()
        settings.strokeWidth = 9.0
        settings.useRandomGradient = true
        settings.cursorShape = .rhombus
        settings.whiteboardTheme = .blackboard

        #expect(settings.shortcut(for: .toggleAnnotate).displayString == "⌃A")
        #expect(settings.shortcut(for: .toggleAnnotateWithoutControls).displayString == "⌃⌥A")
        #expect(settings.shortcut(for: .toggleCursorHighlight).displayString == "⌃S")
        #expect(settings.shortcut(for: .toggleSpotlight).displayString == "⌃L")
        #expect(settings.shortcut(for: .toggleZoom).displayString == "⌃Z")
        #expect(KeyCombo(keyCode: 122, modifiers: [.command]).displayString == "⌘F1")
        #expect(KeyCombo(keyCode: 122, modifiers: [.shift, .command]).displayString == "⇧⌘F1")
        #expect(KeyCombo.isFunctionKeyCode(122))
        #expect(!KeyCombo.isFunctionKeyCode(0))

        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(decoded == settings)

        // Adjusting stroke size keeps pen/shapes, highlighter width, and text font size synchronized and clamped
        var linked = AppSettings()
        let baseStroke = linked.strokeWidth
        let baseHighlighter = linked.highlighterWidth
        let baseFont = linked.textFontSize
        linked.adjustStrokeAndTextSize(stepDelta: 2)
        #expect(abs(linked.strokeWidth - (baseStroke + 2)) < 0.001)
        #expect(abs(linked.highlighterWidth - (baseHighlighter + 6)) < 0.001)
        #expect(abs(linked.textFontSize - (baseFont + 6)) < 0.001)
        linked.adjustStrokeAndTextSize(stepDelta: -30)
        #expect(linked.strokeWidth >= 1.5)
        #expect(linked.highlighterWidth >= 8.0)
        #expect(linked.textFontSize >= 14.0)

        // Global effect-size shortcuts during annotation also scale stroke, highlighter, and text together
        var coord = PresentationCoordinatorState()
        coord.toggleAnnotation(showControls: true, settings: linked)
        var syncedSettings = AppSettings()
        let beforeStroke = syncedSettings.strokeWidth
        let beforeHighlighter = syncedSettings.highlighterWidth
        let beforeText = syncedSettings.textFontSize
        coord.adjustEffectSize(delta: 16.0, settings: &syncedSettings)
        #expect(syncedSettings.strokeWidth > beforeStroke)
        #expect(syncedSettings.highlighterWidth > beforeHighlighter)
        #expect(syncedSettings.textFontSize > beforeText)

        // Thin arrows scale arrowhead smoothly below the old 16pt floor
        let thinArrow = GeometryEngine.arrowGeometry(from: Point2D(x: 0, y: 0), to: Point2D(x: 100, y: 0), lineWidth: 2.0)
        let normalArrow = GeometryEngine.arrowGeometry(from: Point2D(x: 0, y: 0), to: Point2D(x: 100, y: 0), lineWidth: 5.0)
        #expect(abs(thinArrow.leftWing.y) < abs(normalArrow.leftWing.y))
    }

    // MARK: - Offscreen Visual Rendering Verification

    @Test("CoreGraphics offscreen renderer draws annotations, whiteboard, spotlight, halo, ripple, and zoom lens")
    func offscreenRenderProducesRichShowcasePNGs() throws {
        let width = 960
        let height = 540
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        var settings = AppSettings()
        settings.whiteboardTheme = .warmPaper
        settings.whiteboardPattern = .dots

        let ctx1 = try #require(makeBitmapContext(width: width, height: height))
        CanvasRenderer.renderWhiteboard(in: ctx1, bounds: bounds, settings: settings)

        let now = Date().timeIntervalSinceReferenceDate
        let items: [AnnotationItem] = [
            AnnotationItem(
                geometry: .freehand([
                    Point2D(x: 70, y: 420), Point2D(x: 130, y: 465),
                    Point2D(x: 200, y: 410), Point2D(x: 270, y: 455), Point2D(x: 340, y: 420)
                ]),
                style: .gradient(GradientPalette.presets[0]),
                lineWidth: 9,
                createdAt: now
            ),
            AnnotationItem(
                geometry: .highlighter([Point2D(x: 70, y: 330), Point2D(x: 360, y: 330)]),
                style: .solid(.presentifyYellow),
                lineWidth: 26,
                opacity: 0.42,
                createdAt: now
            ),
            AnnotationItem(
                geometry: .arrow(start: Point2D(x: 100, y: 210), end: Point2D(x: 340, y: 270)),
                style: .solid(.presentifyBlue),
                lineWidth: 6,
                createdAt: now
            ),
            AnnotationItem(
                geometry: .rectangle(rect: Rect2D(x: 420, y: 290, width: 210, height: 140), filled: true),
                style: .solid(.presentifyGreen),
                lineWidth: 5,
                createdAt: now
            ),
            AnnotationItem(
                geometry: .circle(rect: Rect2D(x: 680, y: 290, width: 160, height: 160), filled: true),
                style: .gradient(GradientPalette.presets[2]),
                lineWidth: 5,
                createdAt: now
            ),
            AnnotationItem(
                geometry: .text(origin: Point2D(x: 435, y: 220), content: "ScreenMark Native Replica", fontSize: 32),
                style: .solid(.presentifyBlack),
                lineWidth: 4,
                createdAt: now
            )
        ]

        CanvasRenderer.renderAnnotations(
            in: ctx1,
            items: items,
            draftItem: nil,
            selectionRect: Rect2D(x: 80, y: 80, width: 180, height: 90),
            settings: settings,
            now: now,
            selectedItemID: items[3].id
        )

        let img1 = try #require(ctx1.makeImage())
        let png1 = try encodePNG(img1)
        #expect(png1.count > 5_000)

        let ctx2 = try #require(makeBitmapContext(width: width, height: height))
        ctx2.setFillColor(RGBAColor(hex: 0x1E293B).cgColor)
        ctx2.fill(bounds)
        ctx2.setFillColor(RGBAColor(hex: 0x38BDF8).cgColor)
        ctx2.fill(CGRect(x: 320, y: 170, width: 320, height: 200))

        settings.cursorShape = .squircle
        settings.spotlightShape = .circle
        settings.spotlightRadius = 150
        settings.zoomShape = .circle
        settings.zoomLensSize = 180
        settings.zoomShowCrosshair = true

        let input = CursorEffectsRenderInput(
            cursorPointInView: Point2D(x: 480, y: 270),
            isCursorHighlightActive: true,
            cursorHighlightAlphaMultiplier: 1.0,
            isSpotlightActive: true,
            isZoomActive: true,
            ripples: [ClickRipple(screenLocation: Point2D(x: 480, y: 270), createdAt: now - 0.16)],
            screenOriginInGlobal: Point2D(x: 0, y: 0),
            now: now
        )
        CanvasRenderer.renderCursorEffects(
            in: ctx2,
            bounds: bounds,
            input: input,
            settings: settings,
            magnifierImage: img1
        )

        let img2 = try #require(ctx2.makeImage())
        let png2 = try encodePNG(img2)
        #expect(png2.count > 5_000)

        if let outDir = ProcessInfo.processInfo.environment["SCREENMARK_RENDER_OUT"] {
            let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try png1.write(to: dirURL.appendingPathComponent("verify-annotations.png"))
            try png2.write(to: dirURL.appendingPathComponent("verify-cursor-effects.png"))
        }
    }

    @Test("Mosaic brush and block geometry support hit testing, translation, and real-pixel block rendering")
    func mosaicGeometryAndPixelationRendering() throws {
        let stroke = AnnotationItem(
            geometry: .mosaicStroke(
                points: [Point2D(x: 20, y: 20), Point2D(x: 120, y: 20)],
                pixelSize: 12.0
            ),
            style: .solid(.presentifyBlack),
            lineWidth: 24.0
        )
        #expect(GeometryEngine.hitTest(item: stroke, at: Point2D(x: 70, y: 20)))
        #expect(!GeometryEngine.hitTest(item: stroke, at: Point2D(x: 70, y: 90)))

        let block = AnnotationItem(
            geometry: .mosaicRect(rect: Rect2D(x: 40, y: 50, width: 100, height: 60), pixelSize: 14.0),
            style: .solid(.presentifyBlack),
            lineWidth: 4.0
        )
        #expect(GeometryEngine.hitTest(item: block, at: Point2D(x: 90, y: 80)))
        #expect(!GeometryEngine.hitTest(item: block, at: Point2D(x: 10, y: 10)))

        let movedGeo = block.geometry.translated(dx: 25, dy: -10)
        if case .mosaicRect(let movedRect, let px) = movedGeo {
            #expect(abs(movedRect.x - 65) < 0.001)
            #expect(abs(movedRect.y - 40) < 0.001)
            #expect(abs(px - 14.0) < 0.001)
        } else {
            Issue.record("Expected mosaicRect after translation")
        }

        // Render a crisp two-color source image and verify pixelation + mosaic compositing succeeds
        let ctx = try #require(makeBitmapContext(width: 240, height: 160))
        ctx.setFillColor(RGBAColor(hex: 0xFF3B30).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 160))
        ctx.setFillColor(RGBAColor(hex: 0x0A84FF).cgColor)
        ctx.fill(CGRect(x: 120, y: 0, width: 120, height: 160))
        let sourceImg = try #require(ctx.makeImage())

        let pixelated = try #require(CanvasRenderer.makePixelatedImage(from: sourceImg, blockSizePx: 12.0))
        #expect(pixelated.width == 20)
        #expect(pixelated.height == 13)

        let outCtx = try #require(makeBitmapContext(width: 240, height: 160))
        let bounds = CGRect(x: 0, y: 0, width: 240, height: 160)
        outCtx.draw(sourceImg, in: bounds)
        CanvasRenderer.renderAnnotations(
            in: outCtx,
            items: [stroke, block],
            draftItem: nil,
            selectionRect: nil,
            settings: AppSettings(),
            now: Date().timeIntervalSinceReferenceDate,
            mosaicSourceImage: sourceImg,
            canvasBounds: bounds
        )
        let composed = try #require(outCtx.makeImage())
        let png = try encodePNG(composed)
        #expect(png.count > 500)
    }

    // MARK: - Localization (English & Simplified Chinese)

    @Test("English and Simplified Chinese Localizable.strings have full key, non-empty, and format-specifier parity")
    func localizationTablesHaveFullParity() throws {
        let enTable = try #require(L10n.loadStringsTable(for: "en"))
        let zhTable = try #require(L10n.loadStringsTable(for: "zh-Hans"))

        #expect(enTable.count > 100)
        #expect(zhTable.count > 100)
        #expect(enTable != zhTable)
        #expect(enTable["tool.arrow"] == "Arrow")
        #expect(zhTable["tool.arrow"] == "箭头")

        let enKeys = Set(enTable.keys)
        let zhKeys = Set(zhTable.keys)
        #expect(enKeys.subtracting(zhKeys).isEmpty, "Missing zh-Hans keys: \(enKeys.subtracting(zhKeys).sorted())")
        #expect(zhKeys.subtracting(enKeys).isEmpty, "Missing en keys: \(zhKeys.subtracting(enKeys).sorted())")

        let specifierRegex = try NSRegularExpression(pattern: "%(?:\\d+\\$)?[+-]?(?:\\d+)?(?:\\.\\d+)?(?:ll|l)?[@dDuUxXoOfeEgGcCsSp]")
        for key in enKeys.sorted() {
            let enVal = try #require(enTable[key])
            let zhVal = try #require(zhTable[key])
            #expect(!enVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty en value for key \(key)")
            #expect(!zhVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty zh-Hans value for key \(key)")

            let enSpecs = extractFormatSpecifiers(from: enVal, regex: specifierRegex)
            let zhSpecs = extractFormatSpecifiers(from: zhVal, regex: specifierRegex)
            #expect(enSpecs == zhSpecs, "Format specifier mismatch for \(key): en=\(enSpecs) vs zh-Hans=\(zhSpecs)")
        }
    }

    @Test("L10n lookup, formatting, system locale resolution, and AppSettings language persistence work in EN and zh-Hans")
    func localizationLookupAndSettingsPersistence() throws {
        #expect(L10n.resolvedLocaleCode(for: .english, preferredLanguages: ["zh-Hans-CN"]) == "en")
        #expect(L10n.resolvedLocaleCode(for: .simplifiedChinese, preferredLanguages: ["en-US"]) == "zh-Hans")
        #expect(L10n.resolvedLocaleCode(for: .system, preferredLanguages: ["en-US", "zh-Hans-CN"]) == "en")
        #expect(L10n.resolvedLocaleCode(for: .system, preferredLanguages: ["zh-Hans-CN", "en-US"]) == "zh-Hans")
        #expect(L10n.resolvedLocaleCode(for: .system, preferredLanguages: ["ja-JP"]) == "en")

        #expect(L10n.string("tool.arrow", language: .english) == "Arrow")
        #expect(L10n.string("tool.arrow", language: .simplifiedChinese) == "箭头")
        #expect(L10n.format("ocr.stats_badge", language: .english, 42, 3) == "42 chars · 3 lines")
        #expect(L10n.format("ocr.stats_badge", language: .simplifiedChinese, 42, 3) == "42 字 · 3 行")

        let previous = L10n.language
        defer { L10n.language = previous }

        L10n.language = .english
        #expect(DrawingTool.mosaic.displayName == "Mosaic")
        #expect(GlobalHotKeyAction.toggleSpotlight.displayName == "Spotlight")
        #expect(WhiteboardTheme.blackboard.displayName == "Dark Blackboard")

        L10n.language = .simplifiedChinese
        #expect(DrawingTool.mosaic.displayName == "马赛克")
        #expect(GlobalHotKeyAction.toggleSpotlight.displayName == "聚光灯")
        #expect(WhiteboardTheme.blackboard.displayName == "深色黑板")

        // AppSettings language round-trip
        var settings = AppSettings(language: .english)
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(decoded.language == .english)

        // Legacy settings JSON without languageStorage defaults safely to .system
        settings.language = .simplifiedChinese
        let rawObj = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(settings)) as? [String: Any]
        var legacyDict = try #require(rawObj)
        legacyDict.removeValue(forKey: "schemaVersion")
        legacyDict.removeValue(forKey: "language")
        legacyDict.removeValue(forKey: "languageStorage")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyDict)
        let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: legacyData)
        #expect(legacyDecoded.language == .system)

        // New shortcut conflict localization key works in both EN and zh-Hans
        let enConflict = L10n.format("prefs.shortcuts.duplicate_conflict", language: .english, "⌃A", "Annotate")
        let zhConflict = L10n.format("prefs.shortcuts.duplicate_conflict", language: .simplifiedChinese, "⌃A", "屏幕标注")
        #expect(enConflict.contains("⌃A") && enConflict.contains("Annotate"))
        #expect(zhConflict.contains("⌃A") && zhConflict.contains("屏幕标注"))
    }

    @Test("L10n caches resourceBundle and locale Bundles cleanly across repeated lookups")
    func localizationBundleCaching() {
        L10n.resetBundleCaches()
        let firstResource = L10n.resourceBundle
        let secondResource = L10n.resourceBundle
        #expect(firstResource === secondResource)

        let en1 = L10n.bundle(for: "en")
        let en2 = L10n.bundle(for: "en")
        #expect(en1 === en2)

        let zh1 = L10n.bundle(for: "zh-Hans")
        let zh2 = L10n.bundle(for: "zh-Hans")
        #expect(zh1 === zh2)
        #expect(en1 !== zh1)
    }

    @Test("CoreText systemSemiboldFont matches NSFont.systemFont(ofSize:weight:.semibold) metrics for EN and CJK")
    func coreTextFontAlignsWithAppKitSystemSemibold() {
        let size: CGFloat = 28.0
        let ctFont = GeometryEngine.systemSemiboldFont(ofSize: size)
        let nsFont = NSFont.systemFont(ofSize: size, weight: .semibold)
        let nsAsCT = nsFont as CTFont

        #expect(abs(CTFontGetSize(ctFont) - CTFontGetSize(nsAsCT)) < 0.01)
        #expect(abs(CTFontGetAscent(ctFont) - CTFontGetAscent(nsAsCT)) < 0.5)
        #expect(abs(CTFontGetDescent(ctFont) - CTFontGetDescent(nsAsCT)) < 0.5)

        let sample = "ScreenMark 屏幕标注 ABC 123"
        let ctLine = CTLineCreateWithAttributedString(
            CFAttributedStringCreate(nil, sample as CFString, [kCTFontAttributeName: ctFont] as CFDictionary)!
        )
        let nsLine = CTLineCreateWithAttributedString(
            CFAttributedStringCreate(nil, sample as CFString, [kCTFontAttributeName: nsAsCT] as CFDictionary)!
        )
        let ctWidth = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
        let nsWidth = CTLineGetTypographicBounds(nsLine, nil, nil, nil)
        #expect(abs(ctWidth - nsWidth) < 2.0, "Expected aligned width: ct=\(ctWidth) vs ns=\(nsWidth)")

        // Multiline text bounding box grows cleanly across lines
        let singleLine = AnnotationItem(
            geometry: .text(origin: Point2D(x: 50, y: 200), content: "Hello", fontSize: 28),
            style: .solid(.presentifyRed),
            lineWidth: 4
        )
        let multiLine = AnnotationItem(
            geometry: .text(origin: Point2D(x: 50, y: 200), content: "Hello\nWorld\n第三行", fontSize: 28),
            style: .solid(.presentifyRed),
            lineWidth: 4
        )
        #expect(GeometryEngine.boundingBox(of: multiLine).height > GeometryEngine.boundingBox(of: singleLine).height * 2.0)
    }

    @Test("MosaicPixelCache reuses pixelated images across redraws and resets on source change")
    func mosaicPixelCacheAvoidsRepeatedRegeneration() throws {
        let ctx = try #require(makeBitmapContext(width: 240, height: 160))
        ctx.setFillColor(RGBAColor(hex: 0xFF3B30).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 160))
        ctx.setFillColor(RGBAColor(hex: 0x0A84FF).cgColor)
        ctx.fill(CGRect(x: 120, y: 0, width: 120, height: 160))
        let source1 = try #require(ctx.makeImage())
        let source2 = try #require(ctx.makeImage())

        let cache = MosaicPixelCache(maxEntries: 2)
        cache.setSource(source1)

        let bounds = CGRect(x: 0, y: 0, width: 240, height: 160)
        let item12 = AnnotationItem(
            geometry: .mosaicRect(rect: Rect2D(x: 20, y: 20, width: 80, height: 60), pixelSize: 12.0),
            style: .solid(.presentifyBlack),
            lineWidth: 4.0
        )

        // Repeated draws with the same block size must only generate once
        for _ in 0..<5 {
            let outCtx = try #require(makeBitmapContext(width: 240, height: 160))
            CanvasRenderer.renderAnnotations(
                in: outCtx,
                items: [item12],
                draftItem: nil,
                selectionRect: nil,
                settings: AppSettings(),
                now: Date().timeIntervalSinceReferenceDate,
                mosaicSourceImage: source1,
                mosaicCache: cache,
                canvasBounds: bounds
            )
        }
        #expect(cache.generationCount == 1)

        // Different block size generates once more
        let img18a = try #require(cache.pixelatedImage(forPixelSize: 18.0, canvasWidth: 240))
        let img18b = try #require(cache.pixelatedImage(forPixelSize: 18.0, canvasWidth: 240))
        #expect(img18a === img18b)
        #expect(cache.generationCount == 2)

        // Third distinct block size evicts LRU (12) under maxEntries=2
        _ = try #require(cache.pixelatedImage(forPixelSize: 8.0, canvasWidth: 240))
        #expect(cache.generationCount == 3)

        // Switching source invalidates cached entries
        cache.setSource(source2)
        let afterSwap = try #require(cache.pixelatedImage(forPixelSize: 8.0, canvasWidth: 240))
        #expect(afterSwap.width > 0)
        #expect(cache.generationCount == 4)

        cache.setSource(nil)
        #expect(!cache.hasSource)
        #expect(cache.pixelatedImage(forPixelSize: 12.0, canvasWidth: 240) == nil)
    }

    @Test("GeometryEngine.clampRect pulls offscreen toolbar frames back onto visible screens after monitor unplug")
    func clampRectHandlesMonitorDisconnectAndNegativeOrigins() {
        let builtinScreen = Rect2D(x: 0, y: 0, width: 1440, height: 875)
        let leftMonitor = Rect2D(x: -1920, y: 0, width: 1920, height: 1055)

        // Toolbar was positioned on an external monitor to the right (x=2100) that was just unplugged
        let offscreenRight = Rect2D(x: 2100, y: 950, width: 1020, height: 104)
        let clampedToBuiltin = GeometryEngine.clampRect(offscreenRight, intoVisibleFrames: [builtinScreen], margin: 8)
        #expect(clampedToBuiltin.minX >= builtinScreen.minX + 8)
        #expect(clampedToBuiltin.maxX <= builtinScreen.maxX - 8)
        #expect(clampedToBuiltin.minY >= builtinScreen.minY + 8)
        #expect(clampedToBuiltin.maxY <= builtinScreen.maxY - 8)

        // Toolbar mostly on a negative-origin left monitor stays clamped on that left monitor
        let onLeftMonitor = Rect2D(x: -1500, y: 1000, width: 1020, height: 104)
        let clampedLeft = GeometryEngine.clampRect(onLeftMonitor, intoVisibleFrames: [builtinScreen, leftMonitor], margin: 8)
        #expect(clampedLeft.minX >= leftMonitor.minX + 8)
        #expect(clampedLeft.maxX <= leftMonitor.maxX - 8)
        #expect(clampedLeft.maxY <= leftMonitor.maxY - 8)
    }

    @Test("AppSettings detects in-app shortcut conflicts while excluding the action being edited")
    func shortcutConflictDetection() {
        let settings = AppSettings()
        let annotateCombo = settings.shortcut(for: .toggleAnnotate) // ⌃A
        let spotlightCombo = settings.shortcut(for: .toggleSpotlight) // ⌃L

        // Assigning ⌃A to toggleSpotlight conflicts with toggleAnnotate
        #expect(settings.conflictingAction(for: annotateCombo, excluding: .toggleSpotlight) == .toggleAnnotate)
        // Re-assigning ⌃A to toggleAnnotate itself is not a conflict
        #expect(settings.conflictingAction(for: annotateCombo, excluding: .toggleAnnotate) == nil)
        // Assigning ⌃L to toggleZoom conflicts with toggleSpotlight
        #expect(settings.conflictingAction(for: spotlightCombo, excluding: .toggleZoom) == .toggleSpotlight)
        // Unused combo has no conflict
        let unused = KeyCombo(keyCode: 111, modifiers: [.command, .option]) // ⌥⌘F12
        #expect(settings.conflictingAction(for: unused, excluding: .toggleAnnotate) == nil)
    }

    private func extractFormatSpecifiers(from text: String, regex: NSRegularExpression) -> [String] {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }

    private func makeBitmapContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private func encodePNG(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw NSError(domain: "ScreenMarkTests", code: 1)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "ScreenMarkTests", code: 2)
        }
        return data as Data
    }
}
