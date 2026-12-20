import CoreGraphics
import Foundation
import Testing
@testable import ScreenMarkCore

@Suite("P2 Product & Engineering Leap Suite")
struct P2CoreTests {
    @Test("NumberedBubbleCounter auto-increments and renders circled digits ①②③")
    func numberedBubbleIncrement() {
        var counter = NumberedBubbleCounter()
        #expect(counter.takeNext() == 1)
        #expect(counter.takeNext() == 2)
        #expect(counter.takeNext() == 3)
        #expect(NumberedBubbleCounter.displayLabel(for: 1) == "①")
        #expect(NumberedBubbleCounter.displayLabel(for: 3) == "③")
        #expect(NumberedBubbleCounter.displayLabel(for: 21) == "(21)")
    }

    @Test("WindowSnapEngine snaps selection edges to hovered window bounds")
    func windowSnapGeometry() {
        let window = Rect2D(x: 100, y: 80, width: 420, height: 300)
        let raw = Rect2D(x: 104, y: 86, width: 200, height: 140)
        let snapped = WindowSnapEngine.snapRect(raw, to: window, threshold: 12)
        #expect(abs(snapped.minX - window.minX) < 0.001)
        #expect(abs(snapped.minY - window.minY) < 0.001)
        let hovered = WindowSnapEngine.hoveredWindow(at: Point2D(x: 200, y: 200), in: [window])
        #expect(hovered == window)
    }

    @Test("BarcodePayloadParser filters empty payloads and returns primary result")
    func barcodeParserMock() {
        let parsed = BarcodePayloadParser.parse(observations: [
            (symbology: "VNBarcodeSymbologyQR", payload: "https://screenmark.app"),
            (symbology: "VNBarcodeSymbologyEAN13", payload: nil)
        ])
        #expect(parsed.count == 1)
        #expect(BarcodePayloadParser.primaryPayload(from: parsed)?.payload == "https://screenmark.app")
    }

    @Test("BeautifyExporter computes padded output dimensions from content size")
    func beautifyOutputDimensions() {
        let settings = BeautifySettings(padding: 40, cornerRadius: 12, shadowOpacity: 0.3)
        let out = BeautifyExporter.outputDimensions(forContentSize: CGSize(width: 800, height: 600), settings: settings)
        #expect(abs(out.width - 880) < 0.001)
        #expect(abs(out.height - 680) < 0.001)
        let content = BeautifyExporter.contentRect(in: out, settings: settings)
        #expect(abs(content.width - 800) < 0.001)
    }

    @Test("WhiteboardPageStack navigates, inserts pages, and resets cleanly")
    func whiteboardPageStack() {
        var stack = WhiteboardPageStack(pages: [AnnotationDocument(), AnnotationDocument()], currentIndex: 0)
        #expect(stack.pageCount == 2)
        let wentNext = stack.goToNext()
        #expect(wentNext)
        #expect(stack.currentIndex == 1)
        let wentPrev = stack.goToPrevious()
        #expect(wentPrev)
        stack.insertPageAfterCurrent()
        #expect(stack.pageCount == 3)
        #expect(stack.currentIndex == 1)
        stack.clearCurrent()
        #expect(stack.currentDocument.isEmpty)
    }

    @Test("AppSettings schema v3 decode preserves beautify fields with lossy fallback")
    func settingsSchemaV3() {
        #expect(AppSettings.currentSchemaVersion == 3)
        let defaults = AppSettings()
        #expect(defaults.beautifyPadding == 48.0)
        #expect(defaults.beautifyCornerRadius == 16.0)
        let encoded = try! JSONEncoder().encode(defaults)
        let decoded = try! JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(decoded.schemaVersion >= 3)
        #expect(decoded.beautifyShadowOpacity == defaults.beautifyShadowOpacity)
    }

    @Test("LaserTrailState and KeystrokeVisualizerState age out entries")
    func presentationHUDState() {
        var trail = LaserTrailState()
        trail.append(location: Point2D(x: 10, y: 10), at: 100)
        trail.append(location: Point2D(x: 20, y: 12), at: 100.1)
        #expect(trail.visiblePoints(at: 100.2).count == 2)
        #expect(trail.visiblePoints(at: 200).isEmpty)

        var keys = KeystrokeVisualizerState()
        keys.push(label: "⌘C", at: 50)
        #expect(keys.visibleEntries(at: 51).count == 1)
        #expect(keys.visibleEntries(at: 53).isEmpty)
    }
}