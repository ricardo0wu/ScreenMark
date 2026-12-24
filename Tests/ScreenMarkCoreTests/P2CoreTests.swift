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

    @Test("AppSettings schema v4 decode preserves beautify fields with lossy fallback")
    func settingsSchemaV4() {
        #expect(AppSettings.currentSchemaVersion == 4)
        let defaults = AppSettings()
        #expect(defaults.beautifyPadding == 48.0)
        #expect(defaults.beautifyCornerRadius == 16.0)
        let encoded = try! JSONEncoder().encode(defaults)
        let decoded = try! JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(decoded.schemaVersion >= 4)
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

    @Test("PinAnnotationCompositor bakes annotations at native Retina pixel resolution")
    func pinAnnotationCompositorRetinaBaking() throws {
        // Create a 200x120 (2x Retina) solid white base image for a 100x60 logical pin
        let width = 200
        let height = 120
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Failed to create base bitmap context")
            return
        }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let baseImage = try #require(ctx.makeImage())

        let redRect = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 20, y: 15, width: 60, height: 30), filled: true),
            style: .solid(.presentifyRed),
            lineWidth: 4.0
        )
        var settings = AppSettings()
        settings.shapeFillOpacity = 1.0

        let composited = try #require(PinAnnotationCompositor.renderComposite(
            baseImage: baseImage,
            logicalSize: CGSize(width: 100, height: 60),
            items: [redRect],
            settings: settings
        ))
        #expect(composited.width == width)
        #expect(composited.height == height)

        // Read RGBA pixels: center (100, 60) should be red-tinted, corner (2, 2) stays white
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let readCtx = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        readCtx.draw(composited, in: CGRect(x: 0, y: 0, width: width, height: height))

        let centerIdx = (60 * width + 100) * 4
        #expect(pixels[centerIdx] > 200)
        #expect(pixels[centerIdx + 1] < 100)

        let cornerIdx = (2 * width + 2) * 4
        #expect(pixels[cornerIdx] == 255)
        #expect(pixels[cornerIdx + 1] == 255)
        #expect(pixels[cornerIdx + 2] == 255)
    }

    @Test("PinAnnotationToolbarLayout anchors below, flips above near bottom, and clamps to visible screen")
    func pinAnnotationToolbarLayoutPlacement() {
        let screen = Rect2D(x: 0, y: 0, width: 1440, height: 900)
        let toolbarSize = CGSize(width: 520, height: 80)

        // Centered pin with room below -> toolbar appears below pin
        let midPin = Rect2D(x: 500, y: 300, width: 320, height: 200)
        let below = PinAnnotationToolbarLayout.resolveFrame(
            pinFrame: midPin,
            toolbarSize: toolbarSize,
            visibleFrames: [screen]
        )
        #expect(abs(below.maxY - (midPin.minY - 10)) < 1.0)
        #expect(below.minX >= screen.minX + 8)
        #expect(below.maxX <= screen.maxX - 8)

        // Pin near bottom edge -> toolbar flips above pin
        let bottomPin = Rect2D(x: 500, y: 20, width: 320, height: 180)
        let above = PinAnnotationToolbarLayout.resolveFrame(
            pinFrame: bottomPin,
            toolbarSize: toolbarSize,
            visibleFrames: [screen]
        )
        #expect(abs(above.minY - (bottomPin.maxY + 10)) < 1.0)

        // Pin near left edge -> toolbar clamps horizontally to left margin
        let leftPin = Rect2D(x: 10, y: 300, width: 120, height: 120)
        let clampedLeft = PinAnnotationToolbarLayout.resolveFrame(
            pinFrame: leftPin,
            toolbarSize: toolbarSize,
            visibleFrames: [screen]
        )
        #expect(clampedLeft.minX >= screen.minX + 8)

        // Full-height pin -> toolbar falls back inside bottom margin
        let tallPin = Rect2D(x: 400, y: 0, width: 400, height: 900)
        let inside = PinAnnotationToolbarLayout.resolveFrame(
            pinFrame: tallPin,
            toolbarSize: toolbarSize,
            visibleFrames: [screen]
        )
        #expect(inside.minY >= screen.minY + 8)
        #expect(inside.maxY <= screen.maxY - 8)
    }
}