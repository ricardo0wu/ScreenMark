import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ScreenMarkAppKit
@testable import ScreenMarkCore

// MARK: - Test Doubles (DI Mocks)

@MainActor
private final class MockHotKeyService: HotKeyRegistering {
    var onAction: ((GlobalHotKeyAction) -> Void)?
    var onDynamicEscapePressed: (() -> Void)?
    var isDynamicEscapeHotKeyRegistered: Bool = false

    var registerAllCallCount = 0
    var suspendCallCount = 0
    var resumeCallCount = 0
    var dynamicEscapeChanges: [Bool] = []

    @discardableResult
    func registerAll(from settings: AppSettings) -> Set<GlobalHotKeyAction> {
        registerAllCallCount += 1
        return []
    }

    func unregisterAll() {}

    func suspend() {
        suspendCallCount += 1
    }

    @discardableResult
    func resume() -> Set<GlobalHotKeyAction> {
        resumeCallCount += 1
        return []
    }

    func setDynamicEscapeHotKeyEnabled(_ enabled: Bool) {
        if isDynamicEscapeHotKeyRegistered != enabled {
            isDynamicEscapeHotKeyRegistered = enabled
            dynamicEscapeChanges.append(enabled)
        }
    }
}

@MainActor
private final class MockScreenCapture: ScreenCapturing {
    var shouldFailCompose = false
    var composeError: Error = NSError(domain: "MockCapture", code: 13, userInfo: [NSLocalizedDescriptionKey: "Disk full"])
    var composeCallCount = 0
    var lastExplicitSaveURL: URL?
    var onCapture: ((AnnotationDocument, Bool) -> Void)?

    func capture(
        screen: NSScreen,
        cropRectInView: Rect2D?,
        document: AnnotationDocument,
        isWhiteboard: Bool,
        settings: AppSettings,
        excludedWindowNumbers: Set<Int>,
        copyToClipboard: Bool,
        saveToDisk: Bool,
        completion: (@MainActor (Result<ScreenshotResult, Error>) -> Void)?
    ) {
        onCapture?(document, isWhiteboard)
        if shouldFailCompose {
            completion?(.failure(composeError))
        } else if let img = makeTinyImage(), let png = makeTinyPNG(img) {
            completion?(.success(ScreenshotResult(
                cgImage: img,
                pngData: png,
                pixelWidth: img.width,
                pixelHeight: img.height,
                copiedToClipboard: copyToClipboard,
                savedURL: nil
            )))
        }
    }

    func captureDisplaySnapshots(
        for screens: [NSScreen],
        document: AnnotationDocument?,
        isWhiteboard: Bool,
        settings: AppSettings?,
        excludedWindowNumbers: Set<Int>
    ) async throws -> [CGDirectDisplayID: CGImage] {
        if shouldFailCompose { throw composeError }
        guard let img = makeTinyImage() else { return [:] }
        var map: [CGDirectDisplayID: CGImage] = [:]
        for s in screens { map[s.displayID] = img }
        return map
    }

    func composeFromSnapshot(
        snapshotImage: CGImage,
        screenSize: CGSize,
        scale: CGFloat,
        cropRectInView: Rect2D,
        items: [AnnotationItem],
        settings: AppSettings,
        copyToClipboard: Bool,
        saveToDisk: Bool,
        explicitSaveURL: URL?
    ) async throws -> ScreenshotResult {
        composeCallCount += 1
        lastExplicitSaveURL = explicitSaveURL
        if shouldFailCompose {
            throw composeError
        }
        guard let png = makeTinyPNG(snapshotImage) else {
            throw ScreenshotError.encodeFailed
        }
        return ScreenshotResult(
            cgImage: snapshotImage,
            pngData: png,
            pixelWidth: snapshotImage.width,
            pixelHeight: snapshotImage.height,
            copiedToClipboard: copyToClipboard,
            savedURL: explicitSaveURL
        )
    }
}

@MainActor
private final class MockScreenRecordingService: ScreenRecordingServicing {
    var isRecording = false
    var isPaused = false
    var startCount = 0
    var pauseCount = 0
    var resumeCount = 0
    var stopCount = 0
    var cancelCount = 0
    var updateRegionCount = 0
    private(set) var lastUpdateRegion: Rect2D?
    var failStart: Error?
    var failStop: Error?
    var failStopWithNoFrames = false
    var microphoneDeniedOnStart = false
    private(set) var lastOutputURL: URL?

    func start(
        screen: NSScreen,
        selectionRect: Rect2D,
        audioConfig: RecordingAudioConfig,
        excludedWindowNumbers: Set<Int>,
        outputURL: URL
    ) async throws {
        startCount += 1
        if microphoneDeniedOnStart && audioConfig.captureMicrophone {
            throw RecordingServiceError.microphonePermissionDenied
        }
        if let failStart { throw failStart }
        isRecording = true
        isPaused = false
        lastOutputURL = outputURL
        try Data().write(to: outputURL)
    }

    func pause() async {
        pauseCount += 1
        isPaused = true
    }

    func resume() async {
        resumeCount += 1
        isPaused = false
    }

    func updateRegion(_ newRectInDisplayPoints: Rect2D, isFinal: Bool) async throws {
        updateRegionCount += 1
        lastUpdateRegion = newRectInDisplayPoints
    }

    func stop() async throws -> RecordingResult {
        stopCount += 1
        isRecording = false
        if failStopWithNoFrames { throw RecordingServiceError.noFramesCaptured }
        if let failStop { throw failStop }
        let fileURL = lastOutputURL ?? URL(fileURLWithPath: "/tmp/mock.mp4")
        return RecordingResult(
            fileURL: fileURL,
            duration: 3.5,
            pixelWidth: 1280,
            pixelHeight: 720,
            fileSizeBytes: 1024
        )
    }

    func cancel() async {
        cancelCount += 1
        isRecording = false
        isPaused = false
    }
}

private struct MockTextRecognizer: TextRecognizing {
    var result: OCRRecognitionResult = OCRRecognitionResult(text: "Hello ScreenMark", lineCount: 1, characterCount: 16)
    var shouldThrow: Error? = nil

    func recognizeText(in cgImage: CGImage) async throws -> OCRRecognitionResult {
        if let err = shouldThrow { throw err }
        return result
    }
}

@MainActor
private final class MockPermissions: PermissionChecking, LaunchAtLoginManaging {
    var hasScreenRecordingPermission: Bool = true
    var hasAccessibilityPermission: Bool = true
    var requestScreenRecordingCount = 0
    var launchAtLoginCalls: [Bool] = []

    @discardableResult
    func requestScreenRecordingPermission() -> Bool {
        requestScreenRecordingCount += 1
        return hasScreenRecordingPermission
    }

    func probeScreenRecordingLive() async -> Bool {
        hasScreenRecordingPermission
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginCalls.append(enabled)
    }
}

@MainActor
private final class MockPasteboard: PasteboardWriting {
    var writtenStrings: [String] = []
    var writtenPNGCount = 0
    var lastWrittenFileURLs: [URL] = []

    func writeImage(pngData: Data, cgImage: CGImage, playSound: Bool) {
        writtenPNGCount += 1
    }

    func writeString(_ text: String) {
        writtenStrings.append(text)
    }

    func writeFileURLs(_ urls: [URL]) -> Int {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        lastWrittenFileURLs = existing
        return existing.count
    }
}

private func makeTinyImage(width: Int = 64, height: Int = 48) -> CGImage? {
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.9, alpha: 1.0))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()
}

private func makeTinyPNG(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return data as Data
}

@Suite("ScreenMarkAppKit Coordinators, OCR Layout, Levels & Services Suite")
@MainActor
struct ScreenMarkAppTests {
    // MARK: - OCRService Line-Merging & Layout

    @Test("OCRService.assembleText merges top-to-bottom lines, left-to-right columns, and smart CJK/Latin spacing")
    func ocrLineMergingMultiColumnAndMixedCJK() throws {
        let blocks: [OCRTextBlock] = [
            // Bottom line (lowest midY)
            OCRTextBlock(text: "Total:", boundingBox: Rect2D(x: 0.10, y: 0.10, width: 0.15, height: 0.05)),
            OCRTextBlock(text: "$99.00", boundingBox: Rect2D(x: 0.72, y: 0.105, width: 0.18, height: 0.05)),
            // Top line (highest midY) with tight adjacent CJK blocks
            OCRTextBlock(text: "屏幕", boundingBox: Rect2D(x: 0.10, y: 0.80, width: 0.08, height: 0.06)),
            OCRTextBlock(text: "标注", boundingBox: Rect2D(x: 0.185, y: 0.805, width: 0.08, height: 0.06)),
            // Wide second column on same top line
            OCRTextBlock(text: "ScreenMark", boundingBox: Rect2D(x: 0.55, y: 0.80, width: 0.25, height: 0.06)),
            // Middle line: mixed Latin + CJK
            OCRTextBlock(text: "v1.1", boundingBox: Rect2D(x: 0.10, y: 0.45, width: 0.10, height: 0.05)),
            OCRTextBlock(text: "版本说明", boundingBox: Rect2D(x: 0.22, y: 0.452, width: 0.20, height: 0.05)),
            // Empty whitespace block ignored
            OCRTextBlock(text: "   \n ", boundingBox: Rect2D(x: 0.50, y: 0.30, width: 0.05, height: 0.04))
        ]

        let result = try #require(OCRService.assembleText(from: blocks))
        #expect(result.lineCount == 3)
        let lines = result.text.split(separator: "\n").map(String.init)
        #expect(lines == [
            "屏幕标注 ScreenMark",
            "v1.1 版本说明",
            "Total: $99.00"
        ])
        #expect(result.characterCount == result.text.count)
        #expect(OCRService.assembleText(from: []) == nil)
    }

    // MARK: - OverlayWindowLevel Hierarchy

    @Test("OverlayWindowLevel enforces strict monotonic z-ordering with regionCapture strictly above ocrResult")
    func overlayWindowLevelMonotonicHierarchy() {
        let levels = OverlayWindowLevel.allCases
        for idx in 0..<(levels.count - 1) {
            let lower = levels[idx]
            let upper = levels[idx + 1]
            #expect(lower < upper)
            #expect(lower.windowLevel.rawValue < upper.windowLevel.rawValue, "Expected \(lower) < \(upper)")
        }
        #expect(OverlayWindowLevel.regionCapture.windowLevel.rawValue > OverlayWindowLevel.ocrResult.windowLevel.rawValue)
    }

    // MARK: - MagnifierCaptureService Multi-Monitor Negative Coordinates

    @Test("MagnifierCaptureService.computeSourceRect converts negative-origin left and above displays to top-left display-local coords")
    func magnifierSourceRectHandlesNegativeOrigins() {
        // External display to the LEFT of main display: origin (-1920, 0), size 1920x1080
        let leftFrame = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        // Cursor at center of left display: (-960, 540)
        let centerRect = MagnifierCaptureService.computeSourceRect(
            cursor: Point2D(x: -960, y: 540),
            screenFrame: leftFrame,
            lensSize: 240,
            zoomLevel: 2.0
        )
        #expect(abs(centerRect.width - 120) < 0.01)
        #expect(abs(centerRect.height - 120) < 0.01)
        #expect(abs(centerRect.midX - 960) < 0.01)
        #expect(abs(centerRect.midY - 540) < 0.01)

        // Cursor near top-left corner of left display (-1910, 1070) -> clamped to (0, 0) in top-left coords
        let cornerRect = MagnifierCaptureService.computeSourceRect(
            cursor: Point2D(x: -1910, y: 1070),
            screenFrame: leftFrame,
            lensSize: 240,
            zoomLevel: 2.0
        )
        #expect(abs(cornerRect.origin.x - 0) < 0.01)
        #expect(abs(cornerRect.origin.y - 0) < 0.01)

        let above = MagnifierCaptureService.computeSourceRect(
            cursor: Point2D(x: 1490, y: 930),
            screenFrame: CGRect(x: -400, y: 900, width: 1920, height: 1080),
            lensSize: 240,
            zoomLevel: 2
        )
        #expect(above == CGRect(x: 1800, y: 960, width: 120, height: 120))
    }

    // MARK: - AppController & CaptureWorkflowCoordinator via Mocked DI

    private func makeIsolatedController() -> (
        controller: AppController,
        hotKeys: MockHotKeyService,
        capture: MockScreenCapture,
        permissions: MockPermissions,
        defaults: UserDefaults,
        suiteName: String
    ) {
        let suiteName = "com.screenmark.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let hotKeys = MockHotKeyService()
        let capture = MockScreenCapture()
        let permissions = MockPermissions()
        let pasteboard = MockPasteboard()
        let deps = AppDependencies(
            hotKeyService: hotKeys,
            screenCapture: capture,
            recordingService: MockScreenRecordingService(),
            textRecognizer: MockTextRecognizer(),
            permissions: permissions,
            pasteboard: pasteboard,
            launchAtLogin: permissions,
            settingsDefaults: defaults
        )
        let controller = AppController(dependencies: deps, createPanels: false)
        return (controller, hotKeys, capture, permissions, defaults, suiteName)
    }

    @Test("AppController diffs settings updates cleanly without spurious hotkey re-registration or LaunchAtLogin calls")
    func settingsDiffingAndDebouncedFlush() {
        let (controller, hotKeys, _, permissions, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(hotKeys.registerAllCallCount == 1)
        #expect(permissions.launchAtLoginCalls.isEmpty)

        // Changing slider values must NOT re-register hotkeys or call SMAppService
        controller.settings.strokeWidth = 14.0
        controller.settings.spotlightRadius = 220.0
        #expect(hotKeys.registerAllCallCount == 1)
        #expect(permissions.launchAtLoginCalls.isEmpty)

        // Changing launchAtLogin invokes launchAtLogin manager once
        controller.settings.launchAtLogin = true
        #expect(permissions.launchAtLoginCalls == [true])
        #expect(hotKeys.registerAllCallCount == 1)

        // Changing shortcuts re-registers hotkeys once
        controller.settings.shortcuts[.toggleSpotlight] = KeyCombo(keyCode: 120, modifiers: [.command])
        #expect(hotKeys.registerAllCallCount == 2)

        // Synchronous flush persists latest settings immediately
        controller.flushSettingsSave()
        let reloaded = AppSettings.load(from: defaults)
        #expect(abs(reloaded.strokeWidth - 14.0) < 0.001)
        #expect(reloaded.launchAtLogin == true)
    }

    @Test("AppController Esc pass-through toggles dynamic Escape hotkey and zoom permission denial shows banner")
    func escPassThroughAndZoomPermissionFallback() {
        let (controller, hotKeys, _, permissions, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        controller.toggleAnnotation(showControls: true)
        #expect(!hotKeys.isDynamicEscapeHotKeyRegistered)

        controller.enterInteractivePassThrough()
        #expect(controller.state.isInteractivePassThrough)
        #expect(hotKeys.isDynamicEscapeHotKeyRegistered)

        // Pressing Esc again via dynamic hotkey exits pass-through and disarms global Esc
        controller.toggleInteractivePassThrough()
        #expect(!controller.state.isInteractivePassThrough)
        #expect(!hotKeys.isDynamicEscapeHotKeyRegistered)

        // Zoom permission denied -> requests Screen Recording permission & displays localized banner
        permissions.hasScreenRecordingPermission = false
        controller.toggleZoom()
        #expect(permissions.requestScreenRecordingCount == 1)
        #expect(!controller.state.isZoomActive)
        #expect(controller.statusBannerMessage == L10n.string("banner.zoom_permission_required"))
    }

    @Test("Cancelling before the region snapshot arrives restores pass-through and the toolbar")
    func cancelPendingRegionSnapshot() {
        let (controller, hotKeys, _, _, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        controller.toggleAnnotation(showControls: true)
        controller.enterInteractivePassThrough()
        controller.beginRegionScreenshotToClipboard()
        #expect(controller.state.isRegionCaptureActive)
        #expect(!hotKeys.isDynamicEscapeHotKeyRegistered)
        controller.beginRegionScreenshotToClipboard()
        #expect(!controller.state.isRegionCaptureActive)
        #expect(controller.state.overlayVisibility.showFloatingToolbar)
        #expect(hotKeys.isDynamicEscapeHotKeyRegistered)
    }

    @Test("Esc dismisses one presentation layer at a time and releases the shortcut when idle")
    func escapeUnwindsPresentationEffects() {
        let (controller, hotKeys, _, _, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        controller.toggleZoom()
        #expect(hotKeys.isDynamicEscapeHotKeyRegistered)
        controller.toggleSpotlight()
        controller.toggleLaserPointer()
        controller.state.laserTrail.append(location: Point2D(x: 20, y: 20), at: 0)
        controller.toggleShortcutsCheatsheet()
        hotKeys.onDynamicEscapePressed?()
        #expect(!controller.state.isShortcutsCheatsheetVisible)
        #expect(controller.state.isZoomActive)
        hotKeys.onDynamicEscapePressed?()
        #expect(!controller.state.isZoomActive)
        #expect(controller.state.isSpotlightActive)
        hotKeys.onDynamicEscapePressed?()
        #expect(!controller.state.isSpotlightActive)
        #expect(controller.state.isLaserPointerActive)
        #expect(controller.state.isCursorHighlightActive)
        hotKeys.onDynamicEscapePressed?()
        #expect(!controller.state.anyCursorEffectActive)
        #expect(controller.state.laserTrail.points.isEmpty)
        #expect(hotKeys.dynamicEscapeChanges == [true, false])

        controller.toggleShortcutsCheatsheet()
        #expect(hotKeys.isDynamicEscapeHotKeyRegistered)
        hotKeys.onDynamicEscapePressed?()
        #expect(!controller.state.isShortcutsCheatsheetVisible)
        #expect(!hotKeys.isDynamicEscapeHotKeyRegistered)
    }

    @Test("A focused pin, text editor or dialog takes precedence over global Esc")
    func globalEscapeRespectsKeyWindow() throws {
        let (controller, _, _, _, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let image = try #require(makeTinyImage())
        let pin = PinnedScreenshotPanel(
            cgImage: image, pngData: try #require(makeTinyPNG(image)),
            initialFrame: NSRect(x: 0, y: 0, width: 160, height: 80),
            pasteboard: MockPasteboard(), onStatusMessage: { _ in }, onClose: { _ in }
        )
        controller.toggleZoom()
        #expect(controller.shouldRegisterDynamicEscape(keyWindow: nil, modalWindow: nil))
        #expect(!controller.shouldRegisterDynamicEscape(keyWindow: pin, modalWindow: nil))
        #expect(!controller.shouldRegisterDynamicEscape(keyWindow: nil, modalWindow: NSPanel()))
        let screen = try #require(NSScreen.screens.first)
        let canvas = AnnotationOverlayPanel(for: screen, delegate: controller)
        controller.toggleAnnotation(showControls: false)
        #expect(!controller.shouldRegisterDynamicEscape(keyWindow: canvas, modalWindow: nil))
        controller.enterInteractivePassThrough()
        #expect(controller.shouldRegisterDynamicEscape(keyWindow: canvas, modalWindow: nil))
        let text = NSTextView(frame: canvas.contentView!.bounds)
        canvas.contentView?.addSubview(text)
        try #require(canvas.makeFirstResponder(text))
        #expect(!controller.shouldRegisterDynamicEscape(keyWindow: canvas, modalWindow: nil))
        #expect(controller.shouldRegisterDynamicEscape(keyWindow: nil, modalWindow: nil))
    }

    @Test("Selection owns Esc and dismissing the magnifier during a recording leaves the recording intact")
    func escapeDuringCaptureAndRecording() {
        let (controller, hotKeys, _, _, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        controller.toggleZoom()
        controller.state.beginRegionCapture()
        #expect(!hotKeys.isDynamicEscapeHotKeyRegistered)
        hotKeys.onDynamicEscapePressed?()
        #expect(controller.state.isZoomActive)
        controller.state.cancelRegionCapture()
        #expect(hotKeys.isDynamicEscapeHotKeyRegistered)
        controller.state.beginRegionRecordingSelection()
        #expect(!hotKeys.isDynamicEscapeHotKeyRegistered)
        hotKeys.onDynamicEscapePressed?()
        #expect(controller.state.isZoomActive)
        controller.state.beginRegionRecording()
        #expect(hotKeys.isDynamicEscapeHotKeyRegistered)
        hotKeys.onDynamicEscapePressed?()
        #expect(!controller.state.isZoomActive)
        #expect(controller.state.isRegionRecordingActive)
        #expect(!hotKeys.isDynamicEscapeHotKeyRegistered)
    }

    @Test("Canvas Esc closes effects before toggling pass-through and preserves whiteboard content")
    func escapeOnWhiteboard() throws {
        let (controller, hotKeys, _, _, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        controller.toggleWhiteboard()
        controller.commitAnnotation(AnnotationItem(
            geometry: .line(start: Point2D(x: 0, y: 1), end: Point2D(x: 4, y: 5)),
            style: .solid(.presentifyBlue), lineWidth: 2
        ))
        let document = controller.state.whiteboardDocument
        controller.toggleZoom()
        let canvas = AnnotationCanvasView(frame: .zero, displayID: 0)
        canvas.delegate = controller
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false, keyCode: 53
        ))
        canvas.keyDown(with: escape)
        #expect(!controller.state.isZoomActive)
        #expect(!controller.state.isInteractivePassThrough)
        canvas.keyDown(with: escape)
        #expect(controller.state.isInteractivePassThrough)
        controller.toggleSpotlight()
        hotKeys.onDynamicEscapePressed?()
        #expect(!controller.state.isSpotlightActive)
        #expect(controller.state.isInteractivePassThrough)
        #expect(controller.state.whiteboardDocument == document)
    }

    @Test("Exit auto-save keeps the pre-exit document while the toolbar hides", .timeLimit(.minutes(1)))
    func autoSaveUsesCapturedDocument() async throws {
        _ = try #require(NSScreen.screens.first)
        let (controller, _, capture, _, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        controller.settings.autoSaveSessionScreenshots = true
        controller.settings.clearAnnotationsOnExit = true
        controller.toggleAnnotation(showControls: true)
        let item = AnnotationItem(
            geometry: .line(start: Point2D(x: 1, y: 1), end: Point2D(x: 12, y: 12)),
            style: .solid(.presentifyBlue), lineWidth: 2
        )
        controller.commitAnnotation(item)
        let (documents, continuation) = AsyncStream<AnnotationDocument>.makeStream()
        capture.onCapture = { document, _ in
            continuation.yield(document)
            continuation.finish()
        }
        controller.exitAnnotationMode()
        #expect(controller.state.screenDocument.isEmpty)
        var iterator = documents.makeAsyncIterator()
        let snapshot = await iterator.next()
        #expect(snapshot?.items == [item])
        #expect(!controller.state.isTransientlyHiddenForFullCapture)
    }

    @Test("Frozen screenshot composition crops Retina pixels and only writes to the injected pasteboard")
    func composeFrozenSnapshot() async throws {
        let pasteboard = MockPasteboard()
        let service = ScreenshotService(permissions: MockPermissions(), pasteboard: pasteboard)
        let snapshot = try #require(makeTinyImage(width: 128, height: 96))
        for copy in [false, true] {
            let result = try await service.composeFromSnapshot(
                snapshotImage: snapshot, screenSize: CGSize(width: 64, height: 48), scale: 2,
                cropRectInView: Rect2D(x: 12, y: 15, width: 20, height: 16),
                items: [], settings: AppSettings(), copyToClipboard: copy
            )
            #expect(result.pixelWidth == 40 && result.pixelHeight == 32)
            #expect(result.copiedToClipboard == copy)
            #expect(pasteboard.writtenPNGCount == (copy ? 1 : 0))
            #expect(result.pngData.starts(with: [0x89, 0x50, 0x4e, 0x47]))
        }
    }

    @Test("CaptureWorkflowCoordinator recovers overlay visibility cleanly on save error and cancel")
    func captureWorkflowSaveErrorAndCancelRecovery() async throws {
        let (controller, _, capture, _, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let screen = try #require(NSScreen.main ?? NSScreen.screens.first)
        let snapshot = try #require(makeTinyImage(width: 200, height: 150))

        // Start annotating with toolbar visible
        controller.toggleAnnotation(showControls: true)
        #expect(controller.state.overlayVisibility.showFloatingToolbar)

        // Simulate entering region capture
        _ = controller.state.beginRegionCapture()
        #expect(!controller.state.overlayVisibility.showFloatingToolbar)

        // Trigger .save with a failing ScreenCapturing mock -> MUST restore toolbar & clear regionCapture phase
        capture.shouldFailCompose = true
        await controller.captureCoordinator.performSaveAction(
            screen: screen,
            rect: Rect2D(x: 10, y: 10, width: 100, height: 80),
            snapshot: snapshot,
            items: [],
            settings: controller.settings,
            url: URL(fileURLWithPath: "/tmp/nonexistent/test.png")
        )
        #expect(!controller.state.isRegionCaptureActive)
        #expect(capture.composeCallCount == 1)
        #expect(capture.lastExplicitSaveURL?.lastPathComponent == "test.png")
        #expect(controller.state.overlayVisibility.showFloatingToolbar)
        #expect(controller.statusBannerMessage?.contains("Disk full") == true)

        // Successful .copy with autoFinishAnnotationAfterRegionCapture == false preserves canvas
        capture.shouldFailCompose = false
        controller.commitAnnotation(AnnotationItem(
            geometry: .line(start: Point2D(x: 0, y: 0), end: Point2D(x: 50, y: 50)),
            style: .solid(.presentifyRed),
            lineWidth: 4
        ))
        _ = controller.state.beginRegionCapture()
        await controller.captureCoordinator.performCopyAction(
            screen: screen,
            rect: Rect2D(x: 10, y: 10, width: 100, height: 80),
            snapshot: snapshot,
            items: [],
            settings: controller.settings
        )
        #expect(!controller.state.isRegionCaptureActive)
        #expect(controller.state.isAnnotating)
        #expect(!controller.state.screenDocument.isEmpty)
        #expect(controller.state.overlayVisibility.showFloatingToolbar)

        controller.settings.autoFinishAnnotationAfterRegionCapture = true
        controller.state.beginRegionCapture()
        controller.captureCoordinator.handleRegionCaptureAction(.ocr(
            screen: screen, rect: Rect2D(x: 0, y: 0, width: 0, height: 0), snapshot: snapshot
        ))
        #expect(!controller.state.isRegionCaptureActive)
        #expect(!controller.state.screenDocument.isEmpty)
        #expect(controller.state.overlayVisibility.showFloatingToolbar)
    }

    // MARK: - Region recording workflow

    @Test("RecordingWorkflowCoordinator drives start/pause/resume/stop via mock service")
    func recordingWorkflowCoordinatorLifecycle() async {
        let recording = MockScreenRecordingService()
        let permissions = MockPermissions()
        var state = PresentationCoordinatorState()
        let coordinator = RecordingWorkflowCoordinator(
            recordingService: recording,
            permissions: permissions,
            pasteboard: MockPasteboard(),
            getState: { state },
            mutateState: { apply in apply(&state) },
            getSettings: { AppSettings() },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in }
        )
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        coordinator.beginRecordingHandoff(screen: screen, rect: Rect2D(x: 10, y: 10, width: 120, height: 80))
        try? await Task.sleep(for: .milliseconds(120))
        #expect(recording.startCount == 1)
        await coordinator.stopAndSave()
        #expect(recording.stopCount == 1)
        #expect(!state.isRegionRecordingActive)
    }

    @Test("RecordingWorkflowCoordinator handles stop before first frame cleanly")
    func recordingWorkflowCoordinatorNoFramesStop() async {
        let recording = MockScreenRecordingService()
        recording.failStopWithNoFrames = true
        var state = PresentationCoordinatorState()
        let coordinator = RecordingWorkflowCoordinator(
            recordingService: recording,
            permissions: MockPermissions(),
            pasteboard: MockPasteboard(),
            getState: { state },
            mutateState: { apply in apply(&state) },
            getSettings: { AppSettings() },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in }
        )
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        coordinator.beginRecordingHandoff(screen: screen, rect: Rect2D(x: 0, y: 0, width: 80, height: 60))
        try? await Task.sleep(for: .milliseconds(80))
        await coordinator.stopAndSave()
        #expect(!state.isAnyRegionRecordingFlowActive)
    }

    @Test("RecordingWorkflowCoordinator cancel clears recording state")
    func recordingWorkflowCoordinatorCancel() async {
        let recording = MockScreenRecordingService()
        var state = PresentationCoordinatorState()
        let coordinator = RecordingWorkflowCoordinator(
            recordingService: recording,
            permissions: MockPermissions(),
            pasteboard: MockPasteboard(),
            getState: { state },
            mutateState: { apply in apply(&state) },
            getSettings: { AppSettings() },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in }
        )
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        coordinator.beginRecordingHandoff(screen: screen, rect: Rect2D(x: 0, y: 0, width: 80, height: 60))
        try? await Task.sleep(for: .milliseconds(120))
        await coordinator.cancelRecording()
        #expect(recording.cancelCount == 1)
        #expect(!state.isAnyRegionRecordingFlowActive)
    }

    @Test("RecordingWorkflowCoordinator auto-copies finished MP4 when setting enabled")
    func recordingWorkflowAutoCopyOnStop() async throws {
        let recording = MockScreenRecordingService()
        let pasteboard = MockPasteboard()
        var settings = AppSettings()
        settings.recordingAutoCopyToClipboard = true
        var state = PresentationCoordinatorState()
        let coordinator = RecordingWorkflowCoordinator(
            recordingService: recording,
            permissions: MockPermissions(),
            pasteboard: pasteboard,
            getState: { state },
            mutateState: { apply in apply(&state) },
            getSettings: { settings },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in }
        )
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        coordinator.beginRecordingHandoff(screen: screen, rect: Rect2D(x: 4, y: 4, width: 64, height: 48))
        try await Task.sleep(for: .milliseconds(120))
        await coordinator.stopAndSave()
        let outputURL = try #require(recording.lastOutputURL)
        #expect(pasteboard.lastWrittenFileURLs.map(\.path) == [outputURL.path])
    }

    @Test("Recording border ignores mouse; external drag handle is outside crop and flips near screen top")
    @MainActor
    func recordingBorderAndDragHandlePanels() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let rect = Rect2D(x: 120, y: 120, width: 200, height: 150)
        let border = RecordingBorderPanel(screen: screen, selectionRect: rect)
        #expect(border.ignoresMouseEvents == true)
        let handle = RecordingDragHandlePanel(
            screen: screen,
            selectionRect: rect,
            onMoved: { _ in },
            onDragBegin: {},
            onDragEnd: {}
        )
        #expect(handle.ignoresMouseEvents == false)
        #expect(handle.hidesOnDeactivate == false)
        let crop = CGRect(
            x: screen.frame.origin.x + rect.x,
            y: screen.frame.origin.y + rect.y,
            width: rect.width,
            height: rect.height
        )
        let handleFrame = handle.frame
        #expect(handleFrame.intersection(crop).isEmpty)

        let tallCrop = CGRect(
            x: screen.frame.origin.x + 100,
            y: screen.visibleFrame.maxY - 180,
            width: 240,
            height: 160
        )
        let above = RecordingBorderHitTest.dragHandleFrame(
            cropRectScreen: tallCrop,
            screenVisibleFrame: screen.visibleFrame,
            screenFrame: screen.frame
        )
        #expect(above.intersection(tallCrop).isEmpty)
        if tallCrop.maxY + RecordingBorderHitTest.dragHandleAboveSpan > screen.visibleFrame.maxY {
            #expect(above.maxY <= tallCrop.minY)
        }
    }

    @Test("RecordingHUDLayout.resolveFrames: seven crop positions never overlap HUD chrome")
    func recordingHUDLayoutResolveFrames() {
        let visibleFrame = CGRect(x: 0, y: 100, width: 1920, height: 980)
        let dragSize = CGSize(width: RecordingBorderHitTest.dragHandleWidth, height: RecordingBorderHitTest.dragHandleHeight)
        let controlSize = CGSize(width: 300, height: 52)

        func assertDisjointPlacement(cropRectScreen: CGRect, name: String) {
            let (drag, control) = RecordingHUDLayout.resolveFrames(
                cropRectScreen: cropRectScreen,
                dragHandleSize: dragSize,
                controlSize: controlSize,
                visibleFrame: visibleFrame
            )
            #expect(!drag.intersects(control), "overlap in \(name)")
            #expect(
                RecordingHUDLayout.minimumGap(between: drag, and: control) >= RecordingHUDLayout.minElementGap,
                "gap in \(name)"
            )
            #expect(RecordingHUDLayout.isContained(drag, in: visibleFrame), "drag outside in \(name)")
            #expect(RecordingHUDLayout.isContained(control, in: visibleFrame), "control outside in \(name)")
            #expect(drag.intersection(cropRectScreen).isEmpty, "drag over crop in \(name)")
            #expect(control.intersection(cropRectScreen).isEmpty, "control over crop in \(name)")
        }

        let center = CGRect(x: 760, y: 440, width: 400, height: 300)
        assertDisjointPlacement(cropRectScreen: center, name: "center")
        #expect(center.maxY + RecordingHUDLayout.dragAboveGap <= RecordingHUDLayout.resolveFrames(
            cropRectScreen: center, dragHandleSize: dragSize, controlSize: controlSize, visibleFrame: visibleFrame
        ).dragHandleFrame.minY)
        #expect(center.minY - RecordingHUDLayout.controlBelowGap >= RecordingHUDLayout.resolveFrames(
            cropRectScreen: center, dragHandleSize: dragSize, controlSize: controlSize, visibleFrame: visibleFrame
        ).controlFrame.maxY)

        assertDisjointPlacement(
            cropRectScreen: CGRect(x: 600, y: visibleFrame.maxY - 220, width: 360, height: 180),
            name: "nearTop"
        )
        assertDisjointPlacement(
            cropRectScreen: CGRect(x: 600, y: visibleFrame.minY + 40, width: 360, height: 180),
            name: "nearBottom"
        )
        assertDisjointPlacement(
            cropRectScreen: CGRect(x: visibleFrame.minX + 20, y: 400, width: 280, height: 240),
            name: "nearLeft"
        )
        assertDisjointPlacement(
            cropRectScreen: CGRect(x: visibleFrame.maxX - 300, y: 400, width: 280, height: 240),
            name: "nearRight"
        )
        assertDisjointPlacement(
            cropRectScreen: CGRect(x: 900, y: 500, width: 120, height: 120),
            name: "narrow"
        )
        let nearFullscreen = visibleFrame.insetBy(dx: 8, dy: 8)
        let fullHUD = RecordingHUDLayout.resolveFrames(
            cropRectScreen: nearFullscreen,
            dragHandleSize: dragSize,
            controlSize: controlSize,
            visibleFrame: visibleFrame
        )
        #expect(!fullHUD.dragHandleFrame.intersects(fullHUD.controlFrame))
        #expect(
            RecordingHUDLayout.minimumGap(between: fullHUD.dragHandleFrame, and: fullHUD.controlFrame)
                >= RecordingHUDLayout.minElementGap
        )
        #expect(RecordingHUDLayout.isContained(fullHUD.dragHandleFrame, in: visibleFrame))
        #expect(RecordingHUDLayout.isContained(fullHUD.controlFrame, in: visibleFrame))
    }

    @Test("Recording HUD border drag: global screen anchor yields monotonic crop without oscillation")
    func recordingHUDBorderDragMonotonic() {
        let display = CGSize(width: 1920, height: 1080)
        let startCrop = Rect2D(x: 200, y: 180, width: 320, height: 240)
        let startMouse = NSPoint(x: 600, y: 500)
        var crop = startCrop
        var mouse = startMouse

        func step(dx: CGFloat, dy: CGFloat) {
            mouse = NSPoint(x: mouse.x + dx, y: mouse.y + dy)
            crop = RecordingHUDDragTracking.cropRectDuringDrag(
                dragStartMouseScreen: startMouse,
                dragStartCropRect: startCrop,
                currentMouseScreen: mouse,
                displaySize: display
            )
        }

        var lastX = crop.x
        var lastY = crop.y
        for i in 1 ... 12 {
            step(dx: 8, dy: 6)
            #expect(crop.width == startCrop.width)
            #expect(crop.height == startCrop.height)
            #expect(crop.x >= lastX - 0.01, "x oscillation at step \(i)")
            #expect(crop.y >= lastY - 0.01, "y oscillation at step \(i)")
            lastX = crop.x
            lastY = crop.y
        }
        for _ in 1 ... 4 {
            step(dx: -5, dy: -4)
            #expect(crop.width == startCrop.width)
            #expect(crop.height == startCrop.height)
            #expect(crop.x <= lastX + 0.01)
            #expect(crop.y <= lastY + 0.01)
            lastX = crop.x
            lastY = crop.y
        }
        let edgeMouse = NSPoint(x: startMouse.x + 5000, y: startMouse.y + 5000)
        let clamped = RecordingHUDDragTracking.cropRectDuringDrag(
            dragStartMouseScreen: startMouse,
            dragStartCropRect: startCrop,
            currentMouseScreen: edgeMouse,
            displaySize: display
        )
        #expect(clamped.maxX <= Double(display.width) + 0.01)
        #expect(clamped.maxY <= Double(display.height) + 0.01)
        #expect(clamped.width == startCrop.width)
        #expect(clamped.height == startCrop.height)
    }

    @Test("Recording HUD drag locks handle offset mid-drag; release layout stays disjoint")
    func recordingHUDDragHandleOffsetLockAndReleaseLayout() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let visibleFrame = screenFrame.insetBy(dx: 0, dy: 60)
        let handleSize = CGSize(width: RecordingBorderHitTest.dragHandleWidth, height: RecordingBorderHitTest.dragHandleHeight)
        let controlSize = CGSize(width: 320, height: 52)
        let w = 280.0
        let h = 200.0
        var selection = Rect2D(x: 400, y: 400, width: w, height: h)
        let cropScreen = RecordingHUDDragTracking.cropRectScreen(selectionRect: selection, screenFrame: screenFrame)
        let initialHandle = RecordingBorderHitTest.dragHandleFrame(
            cropRectScreen: cropScreen,
            screenVisibleFrame: visibleFrame,
            screenFrame: screenFrame
        )
        let lockedOffset = CGPoint(
            x: initialHandle.origin.x - cropScreen.origin.x,
            y: initialHandle.origin.y - cropScreen.origin.y
        )
        for deltaY in stride(from: 0.0, through: 420.0, by: 35) {
            selection = Rect2D(x: selection.x, y: 400 + deltaY, width: w, height: h)
            let crop = RecordingHUDDragTracking.cropRectScreen(selectionRect: selection, screenFrame: screenFrame)
            let handle = RecordingHUDDragTracking.dragHandleFrameWithLockedOffset(
                cropRectScreen: crop,
                lockedOffsetFromCropOrigin: lockedOffset,
                handleSize: handleSize,
                screenFrame: screenFrame
            )
            #expect(abs((handle.origin.y - crop.origin.y) - lockedOffset.y) < 0.01)
            let resolvedFlip = RecordingBorderHitTest.dragHandleFrame(
                cropRectScreen: crop,
                screenVisibleFrame: visibleFrame,
                screenFrame: screenFrame
            )
            if abs(resolvedFlip.origin.y - handle.origin.y) > 30 {
                #expect(
                    abs((handle.origin.y - crop.origin.y) - lockedOffset.y) < 0.01,
                    "handle must not jump when crop crosses above/below flip threshold"
                )
            }
        }

        let finalCrop = RecordingHUDDragTracking.cropRectScreen(selectionRect: selection, screenFrame: screenFrame)
        let released = RecordingHUDLayout.resolveFrames(
            cropRectScreen: finalCrop,
            dragHandleSize: handleSize,
            controlSize: controlSize,
            visibleFrame: visibleFrame
        )
        #expect(!released.dragHandleFrame.intersects(released.controlFrame))
        #expect(
            RecordingHUDLayout.minimumGap(between: released.dragHandleFrame, and: released.controlFrame)
                >= RecordingHUDLayout.minElementGap
        )
    }

    @Test("RecordingHUDController windowNumbers includes border, drag handle, and control capsule")
    @MainActor
    func recordingHUDWindowNumbers() async throws {
        let hud = RecordingHUDController()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        hud.show(
            screen: screen,
            selectionRect: Rect2D(x: 40, y: 40, width: 160, height: 120),
            onPause: {},
            onResume: {},
            onStop: {},
            onCancel: {},
            onRegionChanged: { _, _ in }
        )
        try await Task.sleep(for: .milliseconds(80))
        let nums = hud.windowNumbers
        #expect(nums.count == 3)
        #expect(nums.contains(hud.borderWindowNumbers.first!))
        #expect(nums.contains(hud.dragHandleWindowNumbers.first!))
        #expect(nums.contains(hud.controlWindowNumber!))
        hud.hide()
    }

    @Test("Recording completion panel outside click dismiss predicate")
    func recordingCompletionOutsideClick() {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [], backing: .buffered, defer: false)
        let other = NSWindow(contentRect: NSRect(x: 200, y: 0, width: 100, height: 100), styleMask: [], backing: .buffered, defer: false)
        #expect(RecordingBorderHitTest.shouldDismissCompletionPanel(eventWindow: other, completionPanel: panel) == true)
        #expect(RecordingBorderHitTest.shouldDismissCompletionPanel(eventWindow: panel, completionPanel: panel) == false)
        #expect(RecordingBorderHitTest.shouldDismissCompletionPanel(eventWindow: nil, completionPanel: panel) == true)
    }

    @Test("Recording localization keys exist in EN and zh-Hans with parity")
    func recordingLocalizationParity() throws {
        let enTable = try #require(L10n.loadStringsTable(for: "en"))
        let zhTable = try #require(L10n.loadStringsTable(for: "zh-Hans"))
        let keys = [
            "recording.hud.move",
            "recording.completion.close"
        ]
        for key in keys {
            #expect(enTable[key] != nil)
            #expect(zhTable[key] != nil)
        }
        #expect(L10n.string("recording.hud.move", language: .english) == "Move")
        #expect(L10n.string("recording.hud.move", language: .simplifiedChinese) == "拖动框")
        #expect(L10n.string("recording.completion.close", language: .english) == "Close")
        #expect(L10n.string("recording.completion.close", language: .simplifiedChinese) == "关闭")
    }

    @Test("RecordingWorkflowCoordinator updateRegion while recording and paused")
    func recordingWorkflowUpdateRegion() async {
        let recording = MockScreenRecordingService()
        var state = PresentationCoordinatorState()
        let coordinator = RecordingWorkflowCoordinator(
            recordingService: recording,
            permissions: MockPermissions(),
            pasteboard: MockPasteboard(),
            getState: { state },
            mutateState: { apply in apply(&state) },
            getSettings: { AppSettings() },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in }
        )
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        coordinator.beginRecordingHandoff(screen: screen, rect: Rect2D(x: 20, y: 20, width: 200, height: 160))
        try? await Task.sleep(for: .milliseconds(120))
        coordinator.handleRecordingRegionChanged(Rect2D(x: 80, y: 60, width: 200, height: 160))
        try? await Task.sleep(for: .milliseconds(40))
        #expect(recording.updateRegionCount == 1)
        await recording.pause()
        coordinator.handleRecordingRegionChanged(Rect2D(x: 100, y: 80, width: 200, height: 160))
        try? await Task.sleep(for: .milliseconds(40))
        #expect(recording.updateRegionCount == 2)
    }

    @Test("RecordingWorkflowCoordinator hangs MP4 on clothesline and copies hung URL")
    func recordingWorkflowHangOnClothesline() async throws {
        let recording = MockScreenRecordingService()
        let pasteboard = MockPasteboard()
        var settings = AppSettings()
        settings.recordingAutoCopyToClipboard = true
        var state = PresentationCoordinatorState()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hang-rec-\(UUID().uuidString)", isDirectory: true)
        let store = ClotheslineStore(stagingDirectory: dir)
        let manager = ClotheslineManager(store: store, pasteboard: pasteboard, createPanel: false)
        let coordinator = RecordingWorkflowCoordinator(
            recordingService: recording,
            permissions: MockPermissions(),
            pasteboard: pasteboard,
            getState: { state },
            mutateState: { apply in apply(&state) },
            getSettings: { settings },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in },
            hangRecordingVideo: { manager.hangRecordingVideo($0) }
        )
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        coordinator.beginRecordingHandoff(screen: screen, rect: Rect2D(x: 4, y: 4, width: 64, height: 48))
        try await Task.sleep(for: .milliseconds(120))
        let outputURL = try #require(recording.lastOutputURL)
        await coordinator.stopAndSave()
        #expect(store.items.count == 1)
        #expect(store.items[0].mediaKind == .video)
        #expect(!FileManager.default.fileExists(atPath: outputURL.path))
        #expect(pasteboard.lastWrittenFileURLs.map(\.path) == [store.items[0].fileURL.path])
    }

    @Test("RecordingWorkflowCoordinator skips auto-copy when setting disabled")
    func recordingWorkflowAutoCopyDisabled() async throws {
        let recording = MockScreenRecordingService()
        let pasteboard = MockPasteboard()
        var settings = AppSettings()
        settings.recordingAutoCopyToClipboard = false
        var state = PresentationCoordinatorState()
        let coordinator = RecordingWorkflowCoordinator(
            recordingService: recording,
            permissions: MockPermissions(),
            pasteboard: pasteboard,
            getState: { state },
            mutateState: { apply in apply(&state) },
            getSettings: { settings },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in }
        )
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        coordinator.beginRecordingHandoff(screen: screen, rect: Rect2D(x: 4, y: 4, width: 64, height: 48))
        try await Task.sleep(for: .milliseconds(120))
        await coordinator.stopAndSave()
        #expect(pasteboard.lastWrittenFileURLs.isEmpty)
    }

    @Test("RecordingWorkflowCoordinator manual copy writes MP4 file URL to pasteboard")
    func recordingWorkflowManualCopy() async throws {
        let pasteboard = MockPasteboard()
        var state = PresentationCoordinatorState()
        let coordinator = RecordingWorkflowCoordinator(
            recordingService: MockScreenRecordingService(),
            permissions: MockPermissions(),
            pasteboard: pasteboard,
            getState: { state },
            mutateState: { apply in apply(&state) },
            getSettings: { AppSettings() },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in }
        )
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("manual-copy-\(UUID().uuidString).mp4")
        try Data([0x00]).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        coordinator.copyRecordingFileToPasteboard(tmp)
        #expect(pasteboard.lastWrittenFileURLs == [tmp])
    }

    @Test("Independent named pasteboard round-trips a temporary MP4 file URL")
    func namedPasteboardMp4FileURL() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.screenmark.test.video-copy-\(UUID().uuidString)"))
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb-mp4-\(UUID().uuidString).mp4")
        try Data([0x00, 0x00, 0x00, 0x1C]).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([tmp as NSURL]))
        let read = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        let roundTrip = try #require(read?.first)
        #expect(roundTrip.standardizedFileURL == tmp.standardizedFileURL)
    }

    // MARK: - PinnedScreenshotManager Lazy Decode & MouseTrackerService Alpha Curves

    @Test("PinnedScreenshotManager stores pngData-only closed history up to 5 entries and lazily decodes on restore")
    func pinnedScreenshotLazyHistoryRestore() throws {
        let manager = PinnedScreenshotManager()
        let img = try #require(makeTinyImage(width: 80, height: 60))
        let png = try #require(makeTinyPNG(img))

        var lastCounts = (0, 0)
        manager.onStateChanged = { active, closed in
            lastCounts = (active, closed)
        }

        // Pin 6 cards and close all -> history caps at 5
        for i in 0..<6 {
            manager.pin(
                cgImage: img,
                pngData: png,
                atScreenRect: NSRect(x: 100 + i * 10, y: 100, width: 80, height: 60),
                onStatusMessage: { _ in }
            )
        }
        #expect(manager.count == 6)
        manager.closeAll()
        #expect(manager.count == 0)
        #expect(manager.closedCount == 5)
        #expect(lastCounts == (0, 5))

        // Restoring lazily decodes CGImage from pngData cleanly
        let restored = manager.restoreLastClosed(onStatusMessage: { _ in })
        #expect(restored)
        #expect(manager.count == 1)
        #expect(manager.closedCount == 4)
        manager.closeAll()
    }

    @Test("CaptureWorkflowCoordinator hang action composes and adds to clothesline store")
    func regionCaptureHangAction() async throws {
        let suiteName = "com.screenmark.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineAppTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        let capture = MockScreenCapture()
        let pasteboard = MockPasteboard()
        let store = ClotheslineStore(stagingDirectory: staging)
        let clothesline = ClotheslineManager(store: store, pasteboard: pasteboard, createPanel: false)
        let controller = AppController(dependencies: AppDependencies(
            hotKeyService: MockHotKeyService(),
            screenCapture: capture,
            recordingService: MockScreenRecordingService(),
            textRecognizer: MockTextRecognizer(),
            permissions: MockPermissions(),
            pasteboard: pasteboard,
            launchAtLogin: MockPermissions(),
            settingsDefaults: defaults
        ), createPanels: false)

        let coordinator = CaptureWorkflowCoordinator(
            screenCapture: capture,
            textRecognizer: MockTextRecognizer(),
            pasteboard: pasteboard,
            overlayManager: OverlayWindowManager(canvasDelegate: controller, createPanels: false),
            getState: { controller.state },
            mutateState: { apply in apply(&controller.state) },
            getSettings: { controller.settings },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in },
            clotheslineManager: clothesline
        )

        let screen = try #require(NSScreen.main ?? NSScreen.screens.first)
        let snapshot = try #require(makeTinyImage(width: 100, height: 80))

        await coordinator.performHangAction(
            screen: screen,
            rect: Rect2D(x: 5, y: 5, width: 50, height: 40),
            snapshot: snapshot,
            items: [],
            settings: AppSettings()
        )

        #expect(capture.composeCallCount == 1)
        #expect(clothesline.itemCount == 1)
        #expect(store.items.first?.pixelWidth == snapshot.width)
    }

    @Test("Clothesline hang layout spaces three cards 20pt apart on a 348pt rope")
    func clotheslineHangLayoutThreeCards() {
        #expect(ClotheslineHangLayout.naturalRopeWidth(itemCount: 3) == 348)
        let rope3: CGFloat = 348
        #expect(ClotheslineHangLayout.cardCenterX(index: 1, itemCount: 3, ropeWidth: rope3)
            - ClotheslineHangLayout.cardCenterX(index: 0, itemCount: 3, ropeWidth: rope3) == 104)
    }

    @Test("Clothesline hang layout enforces minimum rope width for a single card")
    func clotheslineHangLayoutSingleCard() {
        #expect(ClotheslineHangLayout.ropeWidth(itemCount: 1) == 336)
    }

    @Test("Clothesline panel policy shows empty rope when user opens from menu bar")
    func clotheslinePanelVisibilityPolicy() {
        #expect(!ClotheslinePanelPolicy.shouldShow(itemCount: 0, showsEmptyLine: false))
        #expect(ClotheslinePanelPolicy.shouldShow(itemCount: 0, showsEmptyLine: true))
        #expect(ClotheslinePanelPolicy.shouldShow(itemCount: 2, showsEmptyLine: false))
        #expect(ClotheslinePanelPolicy.shouldShow(itemCount: 1, showsEmptyLine: true))
    }

    @Test("ClotheslineManager showClothesline enables empty-line preview when store is empty")
    func clotheslineShowEmptyFromMenuBar() {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineShow-\(UUID().uuidString)", isDirectory: true)
        let store = ClotheslineStore(stagingDirectory: staging)
        let manager = ClotheslineManager(store: store, pasteboard: MockPasteboard(), createPanel: false)
        #expect(manager.itemCount == 0)
        manager.showClothesline()
        #expect(manager.viewModel.showsEmptyLine)
        #expect(ClotheslinePanelPolicy.shouldShow(itemCount: manager.itemCount, showsEmptyLine: manager.viewModel.showsEmptyLine))
        manager.dismissEmptyClothesline()
        #expect(!manager.viewModel.showsEmptyLine)
    }

    @Test("ClotheslinePanel keeps hidesOnDeactivate false and empty showClothesline is on-screen")
    @MainActor
    func clotheslinePanelEmptyPreviewVisibility() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslinePanel-\(UUID().uuidString)", isDirectory: true)
        let store = ClotheslineStore(stagingDirectory: staging)
        let manager = ClotheslineManager(store: store, pasteboard: MockPasteboard(), createPanel: true)
        guard let screen = NSScreen.screens.first else { return }
        manager.showClothesline(preferredScreen: screen)
        try await Task.sleep(for: .milliseconds(80))
        let panel = try #require(manager.panel)
        #expect(panel.hidesOnDeactivate == false)
        #expect(panel.isFloatingPanel == true)
        #expect(panel.isVisible)
        #expect(panel.frame.width > 0)
        #expect(panel.frame.height > 0)
        #expect(ClotheslinePanelPolicy.isFrameInsideVisibleArea(panel.frame, visibleFrame: screen.visibleFrame))
        panel.orderOut(nil)
    }

    @Test("ClotheslineManager hide keeps items and show or hang restores visibility")
    @MainActor
    func clotheslineHideShowPreservesItems() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineHide-\(UUID().uuidString)", isDirectory: true)
        let store = ClotheslineStore(stagingDirectory: staging)
        let manager = ClotheslineManager(store: store, pasteboard: MockPasteboard(), createPanel: true)
        guard let screen = NSScreen.screens.first else { return }
        let pngData = try makeSolidPNGData(width: 32, height: 24)
        manager.hang(pngData: pngData, pixelWidth: 32, pixelHeight: 24, on: screen)
        try await Task.sleep(for: .milliseconds(80))
        #expect(manager.itemCount == 1)
        let panel = try #require(manager.panel)
        #expect(panel.isVisible)
        manager.hideClothesline()
        #expect(!panel.isVisible)
        #expect(manager.itemCount == 1)
        manager.showClothesline(preferredScreen: screen)
        try await Task.sleep(for: .milliseconds(80))
        #expect(panel.isVisible)
        manager.hideClothesline()
        manager.hang(pngData: pngData, pixelWidth: 32, pixelHeight: 24, on: screen)
        try await Task.sleep(for: .milliseconds(80))
        #expect(panel.isVisible)
        panel.orderOut(nil)
    }

    @Test("ClotheslineManager hang shows panel with non-zero frame on preferred screen")
    @MainActor
    func clotheslineHangShowsPanel() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineHang-\(UUID().uuidString)", isDirectory: true)
        let store = ClotheslineStore(stagingDirectory: staging)
        let manager = ClotheslineManager(store: store, pasteboard: MockPasteboard(), createPanel: true)
        guard let screen = NSScreen.screens.first else { return }
        let pngData = try makeSolidPNGData(width: 40, height: 30)
        manager.hang(pngData: pngData, pixelWidth: 40, pixelHeight: 30, on: screen)
        try await Task.sleep(for: .milliseconds(80))
        let panel = try #require(manager.panel)
        #expect(panel.isVisible)
        #expect(ClotheslinePanelPolicy.isFrameInsideVisibleArea(panel.frame, visibleFrame: screen.visibleFrame))
        panel.orderOut(nil)
    }

    @Test("AppController showClothesline clears collapse and shows via manager policy")
    @MainActor
    func appControllerShowClotheslineRoutesToManager() async throws {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineRoute-\(UUID().uuidString)", isDirectory: true)
        let store = ClotheslineStore(stagingDirectory: staging)
        let manager = ClotheslineManager(store: store, pasteboard: MockPasteboard(), createPanel: false)
        manager.setCollapsedExpanded(true)
        manager.showClothesline()
        #expect(!manager.viewModel.isCollapsed)
        #expect(manager.viewModel.showsEmptyLine)
        #expect(ClotheslinePanelPolicy.shouldShow(itemCount: 0, showsEmptyLine: true))
    }

    private func makeSolidPNGData(width: Int, height: Int) throws -> Data {
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            struct Fail: Error {}
            throw Fail()
        }
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else {
            struct Fail: Error {}
            throw Fail()
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            struct Fail: Error {}
            throw Fail()
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    @Test("Clothesline drag threshold uses cumulative distance not per-event delta")
    func clotheslineDragThresholdMath() {
        let start = CGPoint(x: 10, y: 10)
        #expect(!ClotheslineDragMetrics.exceedsDragThreshold(from: start, to: CGPoint(x: 11, y: 10)))
        #expect(!ClotheslineDragMetrics.exceedsDragThreshold(from: start, to: CGPoint(x: 12, y: 11)))
        #expect(ClotheslineDragMetrics.exceedsDragThreshold(from: start, to: CGPoint(x: 14, y: 10)))
        #expect(ClotheslineDragMetrics.exceedsDragThreshold(from: start, to: CGPoint(x: 10, y: 14)))
        let slowSteps = [CGPoint(x: 11, y: 10), CGPoint(x: 12, y: 10), CGPoint(x: 13, y: 10), CGPoint(x: 14, y: 10)]
        var passed = false
        for step in slowSteps where ClotheslineDragMetrics.exceedsDragThreshold(from: start, to: step) {
            passed = true
        }
        #expect(passed)
    }

    @Test("Clothesline drag preview makes room in either direction and clamps to the rope")
    func clotheslineReorderPositions() {
        let id = UUID()
        let right = ClotheslineReorder(id: id, source: 0, count: 4, centerX: 1_000)
        #expect((0..<4).map(right.previewIndex) == [3, 0, 1, 2])
        let left = ClotheslineReorder(id: id, source: 2, count: 4, centerX: -30)
        #expect((0..<4).map(left.previewIndex) == [1, 2, 0, 3])
        let two = ClotheslineReorder(id: id, source: 1, count: 2, centerX: 165)
        #expect(two.destination == 0)
        let stay = ClotheslineReorder(id: id, source: 1, count: 3, centerX: 160)
        #expect((0..<3).map(stay.previewIndex) == [0, 1, 2])
    }

    @Test("Dragging previews without writing, Esc cancels, and a drop updates Copy All and saved order")
    func clotheslineDragLifecycle() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClotheslineDrag-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pasteboard = MockPasteboard()
        let store = ClotheslineStore(stagingDirectory: dir)
        let manager = ClotheslineManager(store: store, pasteboard: pasteboard, createPanel: true)
        let png = try makeSolidPNGData(width: 32, height: 24)
        for i in 0..<7 {
            try store.addItem(pngData: png, pixelWidth: 32, pixelHeight: 24, now: Date(timeIntervalSince1970: Double(i)))
        }
        manager.restoreOnLaunch()
        defer { manager.hideClothesline() }
        let panel = try #require(manager.panel)
        try await Task.sleep(for: .milliseconds(80))
        let root = try #require(panel.contentView)
        root.layoutSubtreeIfNeeded()
        func findFirstCard(_ view: NSView) -> ClotheslineDragSourceView? {
            if let card = view as? ClotheslineDragSourceView { return card }
            for child in view.subviews {
                if let card = findFirstCard(child) { return card }
            }
            return nil
        }
        let card = try #require(findFirstCard(root))
        let clip = try #require(card.enclosingScrollView?.contentView)
        let start = card.convert(NSPoint(x: card.bounds.midX, y: card.bounds.midY), to: nil)
        let third = NSPoint(x: start.x + 208, y: start.y)
        let original = store.items
        func event(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        card.mouseDown(with: try event(.leftMouseDown, at: start))
        card.mouseDragged(with: try event(.leftMouseDragged, at: third))
        #expect(manager.viewModel.reorder?.destination == 2)
        #expect(store.items == original)
        panel.sendEvent(escape)
        card.mouseUp(with: try event(.leftMouseUp, at: third))
        #expect(manager.viewModel.reorder == nil)
        #expect(!manager.isHiddenByUser)
        #expect(store.items == original)

        card.mouseDown(with: try event(.leftMouseDown, at: start))
        let edge = clip.convert(NSPoint(x: clip.bounds.maxX - 3, y: clip.bounds.midY), to: nil)
        card.mouseDragged(with: try event(.leftMouseDragged, at: edge))
        try await Task.sleep(for: .milliseconds(240))
        #expect(clip.bounds.minX > 0)
        let target = try #require(manager.viewModel.reorder?.destination)
        #expect(target >= 4)
        card.mouseUp(with: try event(.leftMouseUp, at: edge))
        var expected = original
        let first = expected.removeFirst()
        expected.insert(first, at: target)
        #expect(store.items == expected)
        #expect(manager.viewModel.items == expected)
        #expect(manager.copyAllItems() == 7)
        #expect(pasteboard.lastWrittenFileURLs == expected.map(\.fileURL))
        panel.sendEvent(escape)
        #expect(manager.isHiddenByUser)
        #expect(!panel.isVisible)
        let restored = ClotheslineStore(stagingDirectory: dir).loadExistingItems()
        #expect(restored.map(\.fileURL) == expected.map(\.fileURL))
    }

    @Test("Clothesline localization keys exist in EN and zh-Hans with parity")
    func clotheslineLocalizationParity() throws {
        let enTable = try #require(L10n.loadStringsTable(for: "en"))
        let zhTable = try #require(L10n.loadStringsTable(for: "zh-Hans"))
        let keys = [
            "region.bar.hang",
            "clothesline.title",
            "clothesline.collect",
            "clothesline.copy_all",
            "clothesline.drag_handle_tooltip",
            "banner.clothesline_reorder_failed",
            "banner.clothesline_copy_all",
            "clothesline.empty_hint",
            "menubar.clothesline_show",
            "clothesline.hide",
            "menubar.clothesline_collect",
            "menubar.clothesline_copy_all",
            "menubar.clothesline_reset_position"
        ]
        for key in keys {
            #expect(enTable[key] != nil)
            #expect(zhTable[key] != nil)
        }
        #expect(L10n.string("region.bar.hang", language: .english) == "Hang on Clothesline")
        #expect(L10n.string("region.bar.hang", language: .simplifiedChinese) == "挂起")
        #expect(L10n.string("clothesline.collect", language: .simplifiedChinese) == "收衣服")
        #expect(L10n.string("clothesline.copy_all", language: .english) == "Copy All")
        #expect(L10n.string("clothesline.copy_all", language: .simplifiedChinese) == "全部复制")
    }

    @Test("ClotheslineManager copyAllItems respects empty list and missing files")
    func clotheslineCopyAllItems() throws {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineCopyAll-\(UUID().uuidString)", isDirectory: true)
        let store = ClotheslineStore(stagingDirectory: staging)
        let pasteboard = MockPasteboard()
        let manager = ClotheslineManager(store: store, pasteboard: pasteboard, createPanel: false)

        #expect(manager.copyAllItems() == 0)
        #expect(pasteboard.lastWrittenFileURLs.isEmpty)

        guard let cg = makeTinyImage(), let png = makeTinyPNG(cg) else {
            Issue.record("Could not create PNG")
            return
        }
        try store.addItem(pngData: png, pixelWidth: 64, pixelHeight: 48)
        try store.addItem(pngData: png, pixelWidth: 64, pixelHeight: 48)
        manager.restoreOnLaunch()

        let copied = manager.copyAllItems()
        #expect(copied == 2)
        #expect(pasteboard.lastWrittenFileURLs.count == 2)
    }

    @Test("ClotheslinePositioning keeps custom anchor when panel height changes")
    func clotheslinePositioningAnchor() {
        let vf = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let defaultFrame = ClotheslinePositioning.resolveFrame(
            visibleFrame: vf,
            panelSize: NSSize(width: 400, height: 180),
            customAnchorTopCenter: nil
        )
        #expect(abs(defaultFrame.midX - vf.midX) < 0.5)

        let anchor = NSPoint(x: 420, y: 700)
        let tall = ClotheslinePositioning.resolveFrame(
            visibleFrame: vf,
            panelSize: NSSize(width: 360, height: 200),
            customAnchorTopCenter: anchor
        )
        let short = ClotheslinePositioning.resolveFrame(
            visibleFrame: vf,
            panelSize: NSSize(width: 360, height: 120),
            customAnchorTopCenter: anchor
        )
        #expect(abs(tall.midX - anchor.x) < 0.5)
        #expect(abs(short.midX - anchor.x) < 0.5)
        #expect(abs(tall.maxY - anchor.y) < 0.5)
        #expect(abs(short.maxY - anchor.y) < 0.5)
        #expect(vf.contains(tall))
        #expect(vf.contains(short))
    }

    @Test("ClotheslineHoverPreviewLayout scales landscape portrait and clamp sizes")
    func clotheslineHoverPreviewLayoutSizes() {
        let landscape = ClotheslineHoverPreviewLayout.previewSize(pixelWidth: 1600, pixelHeight: 900)
        #expect(landscape.width <= ClotheslineHoverPreviewLayout.maxWidth + 0.5)
        #expect(landscape.height <= ClotheslineHoverPreviewLayout.maxHeight + 0.5)
        #expect(landscape.width > landscape.height)

        let portrait = ClotheslineHoverPreviewLayout.previewSize(pixelWidth: 900, pixelHeight: 1600)
        #expect(portrait.height >= portrait.width)

        let tiny = ClotheslineHoverPreviewLayout.previewSize(pixelWidth: 40, pixelHeight: 30)
        #expect(min(tiny.width, tiny.height) >= ClotheslineHoverPreviewLayout.minEdge - 0.5)

        let vf = NSRect(x: 0, y: 0, width: 800, height: 600)
        let placement = ClotheslineHoverPreviewLayout.placement(
            cardBottomCenter: NSPoint(x: 400, y: 40),
            previewSize: CGSize(width: 300, height: 220),
            visibleFrame: vf
        )
        #expect(placement.showsAbove)
        #expect(vf.insetBy(dx: 8, dy: 8).contains(NSRect(origin: placement.origin, size: placement.size)))
    }

    @Test("Clothesline hover preview panel flags and windowNumbers include both panels")
    func clotheslineHoverPreviewPanelExclusions() async throws {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClotheslineHover-\(UUID().uuidString)", isDirectory: true)
        let store = ClotheslineStore(stagingDirectory: staging)
        let manager = ClotheslineManager(store: store, pasteboard: MockPasteboard(), createPanel: true)
        guard let hover = manager.hoverPreviewPanel else {
            Issue.record("Missing hover preview panel")
            return
        }
        #expect(hover.hidesOnDeactivate == false)
        #expect(hover.ignoresMouseEvents == true)
        manager.showClothesline(preferredScreen: NSScreen.main ?? NSScreen.screens.first!)
        try await Task.sleep(nanoseconds: 50_000_000)
        let nums = manager.windowNumbers
        #expect(nums.count == 2)
        #expect(nums.contains(hover.windowNumber))
        #expect(nums.contains(manager.windowNumber ?? -1))
    }

    @Test("MouseTrackerService computes accurate cursorHighlightAlpha curves across always, whileMoving, and onClick modes")
    func mouseTrackerAlphaCurves() {
        let tracker = MouseTrackerService()
        var settings = AppSettings()
        let t0 = tracker.lastMoveTimestamp

        settings.cursorTriggerMode = .always
        #expect(abs(tracker.cursorHighlightAlpha(settings: settings, now: t0 + 10.0) - 1.0) < 0.001)

        settings.cursorTriggerMode = .whileMoving
        settings.cursorIdleFadeDelay = 1.0
        #expect(abs(tracker.cursorHighlightAlpha(settings: settings, now: t0 + 0.5) - 1.0) < 0.001)
        let midFade = tracker.cursorHighlightAlpha(settings: settings, now: t0 + 1.225)
        #expect(midFade > 0.3 && midFade < 0.7)
        #expect(abs(tracker.cursorHighlightAlpha(settings: settings, now: t0 + 2.0)) < 0.001)

        settings.cursorTriggerMode = .onClick
        #expect(abs(tracker.cursorHighlightAlpha(settings: settings, now: t0)) < 0.001)
    }

    @Test("CaptureWorkflowCoordinator pin re-annotation edits, bakes, preserves items for re-edit, cancels, and cleans up on close")
    func pinReannotationEndToEndLifecycle() throws {
        let pasteboard = MockPasteboard()
        let suiteName = "com.screenmark.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let controller = AppController(dependencies: AppDependencies(
            hotKeyService: MockHotKeyService(),
            screenCapture: MockScreenCapture(),
            recordingService: MockScreenRecordingService(),
            textRecognizer: MockTextRecognizer(),
            permissions: MockPermissions(),
            pasteboard: pasteboard,
            launchAtLogin: MockPermissions(),
            settingsDefaults: defaults
        ), createPanels: false)
        var banners: [String] = []

        let coordinator = CaptureWorkflowCoordinator(
            screenCapture: MockScreenCapture(),
            textRecognizer: MockTextRecognizer(),
            pasteboard: pasteboard,
            overlayManager: OverlayWindowManager(canvasDelegate: controller, createPanels: false),
            getState: { controller.state },
            mutateState: { apply in apply(&controller.state) },
            getSettings: { controller.settings },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { banners.append($0) }
        )

        let img = try #require(makeTinyImage(width: 120, height: 80))
        let png = try #require(makeTinyPNG(img))
        let panel = coordinator.pinnedScreenshotManager.pin(
            cgImage: img,
            pngData: png,
            atScreenRect: NSRect(x: 200, y: 200, width: 120, height: 80),
            onStatusMessage: { banners.append($0) }
        )
        let originalPNG = panel.pinnedView.pngData

        coordinator.beginPinReannotation(panel)
        #expect(coordinator.isReannotatingPin == true)
        #expect(panel.pinnedView.isReannotating == true)
        #expect(coordinator.pinAnnotationToolbarWindowNumber != nil)

        // Add an annotation, test undo/redo, then apply
        let stroke = AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 10, y: 10, width: 80, height: 50), filled: true),
            style: .solid(.presentifyRed),
            lineWidth: 4.0
        )
        panel.pinnedView.appendReannotationItem(stroke)
        #expect(panel.pinnedView.reannotationDocument.items.count == 1)
        panel.pinnedView.undoReannotation()
        #expect(panel.pinnedView.reannotationDocument.items.isEmpty)
        panel.pinnedView.redoReannotation()
        #expect(panel.pinnedView.reannotationDocument.items.count == 1)

        let applied = coordinator.finishActivePinReannotation(copyToClipboard: true, saveToDisk: false)
        #expect(applied == true)
        #expect(coordinator.isReannotatingPin == false)
        #expect(panel.pinnedView.isReannotating == false)
        #expect(coordinator.pinAnnotationToolbarWindowNumber == nil)
        #expect(panel.pinnedView.committedAnnotations.count == 1)
        #expect(panel.pinnedView.pngData != originalPNG)
        #expect(pasteboard.writtenPNGCount == 1)

        // Re-enter re-annotation -> previous committed annotation is restored for non-destructive editing
        coordinator.beginPinReannotation(panel)
        #expect(panel.pinnedView.reannotationDocument.items.count == 1)
        let extra = AnnotationItem(
            geometry: .arrow(start: Point2D(x: 5, y: 5), end: Point2D(x: 90, y: 60)),
            style: .solid(.presentifyBlue),
            lineWidth: 4.0
        )
        panel.pinnedView.appendReannotationItem(extra)
        #expect(panel.pinnedView.reannotationDocument.items.count == 2)

        // Cancel discards unsaved edits and keeps previous committed item + PNG intact
        let bakedPNG = panel.pinnedView.pngData
        coordinator.cancelActivePinReannotation()
        #expect(coordinator.isReannotatingPin == false)
        #expect(coordinator.pinAnnotationToolbarWindowNumber == nil)
        #expect(panel.pinnedView.committedAnnotations.count == 1)
        #expect(panel.pinnedView.pngData == bakedPNG)
        #expect(pasteboard.writtenPNGCount == 1)

        // Closing the pin while re-annotating tears down the toolbar cleanly
        coordinator.beginPinReannotation(panel)
        #expect(coordinator.pinAnnotationToolbarWindowNumber != nil)
        coordinator.closeAllPinnedScreenshots()
        #expect(coordinator.isReannotatingPin == false)
        #expect(coordinator.pinAnnotationToolbarWindowNumber == nil)
    }

    @Test("A pin hangs its applied full-resolution PNG only once and stays open on write failure")
    func pinHangOnClothesline() throws {
        let (controller, _, capture, _, defaults, suiteName) = makeIsolatedController()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("PinHang-\(UUID())")
        defer { try? FileManager.default.removeItem(at: staging) }
        let pasteboard = MockPasteboard()
        let store = ClotheslineStore(stagingDirectory: staging)
        var banners: [String] = []
        let clothesline = ClotheslineManager(
            store: store, pasteboard: pasteboard, createPanel: false, showBanner: { banners.append($0) }
        )
        let coordinator = CaptureWorkflowCoordinator(
            screenCapture: capture,
            textRecognizer: MockTextRecognizer(),
            pasteboard: pasteboard,
            overlayManager: OverlayWindowManager(canvasDelegate: controller, createPanels: false),
            getState: { controller.state },
            mutateState: { apply in apply(&controller.state) },
            getSettings: { controller.settings },
            excludedWindowNumbersProvider: { [] },
            capturePreviousAppFocus: {},
            restorePreviousAppFocus: {},
            showBanner: { _ in },
            clotheslineManager: clothesline
        )
        let pins = coordinator.pinnedScreenshotManager
        defer { pins.closeAll() }
        let image = try #require(makeTinyImage(width: 400, height: 240))
        let png = try #require(makeTinyPNG(image))
        let frame = NSRect(x: 200, y: 200, width: 200, height: 120)
        let panel = pins.pin(cgImage: image, pngData: png, atScreenRect: frame, onStatusMessage: { _ in })
        let other = pins.pin(cgImage: image, pngData: png, atScreenRect: frame, onStatusMessage: { _ in })
        let view = panel.pinnedView
        coordinator.beginPinReannotation(panel)
        view.appendReannotationItem(AnnotationItem(
            geometry: .rectangle(rect: Rect2D(x: 10, y: 10, width: 80, height: 50), filled: true),
            style: .solid(.presentifyRed),
            lineWidth: 4
        ))
        view.onRequestHang?()
        #expect(store.items.isEmpty)
        #expect(coordinator.isReannotatingPin)
        try #require(coordinator.finishActivePinReannotation(copyToClipboard: false, silent: true))
        let annotated = view.pngData
        #expect(annotated != png)

        // A file in place of the staging directory forces a write failure.
        try Data().write(to: staging)
        view.setControlsVisibleForPreview(true)
        view.layoutSubtreeIfNeeded()
        let button = try #require(view.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
            .first { $0.toolTip == L10n.string("pin.menu.hang") })
        #expect(!button.isHidden)
        let buttonAction = try #require(button.action)
        #expect(NSApp.sendAction(buttonAction, to: button.target, from: button))
        #expect(banners.count == 1)
        #expect(pins.count == 2)
        #expect(pins.closedCount == 0)
        #expect(store.items.isEmpty)
        #expect(view.pngData == annotated)

        try FileManager.default.removeItem(at: staging)
        panel.setScale(0.5)
        view.layoutSubtreeIfNeeded()
        #expect(button.isHidden)
        let menu = view.makePinContextMenu()
        let menuItem = try #require(menu.items.first { $0.title == L10n.string("pin.menu.hang") })
        let menuAction = try #require(menuItem.action)
        #expect(NSApp.sendAction(menuAction, to: menuItem.target, from: menuItem))
        #expect(store.items.count == 1)
        view.onRequestHang?() // A second click during the fade must not create a duplicate.
        #expect(pins.count == 1)
        #expect(pins.panels.first === other)
        #expect(pins.closedCount == 1)
        #expect(store.items.count == 1)
        let item = try #require(store.items.first)
        #expect(item.pixelWidth == image.width)
        #expect(item.pixelHeight == image.height)
        #expect(try Data(contentsOf: item.fileURL) == annotated)
        #expect(pasteboard.writtenPNGCount == 0)
        #expect(capture.composeCallCount == 0)

        let didRestore = pins.restoreLastClosed(onStatusMessage: { _ in })
        try #require(didRestore)
        let restored = try #require(pins.panels.last)
        #expect(restored.pinnedView.pngData == annotated)
        #expect(restored.pinnedView.onRequestHang != nil)
    }

    @Test("Pin menu and re-annotation localization keys exist in EN and zh-Hans with parity")
    func pinReannotationLocalizationParity() {
        let keys = [
            "pin.menu.hang",
            "pin.menu.reannotate",
            "pin.status.reannotate",
            "pin.status.reannotate_applied",
            "pin.status.reannotate_cancelled",
            "pin.bar.done",
            "pin.bar.cancel",
            "pin.bar.save",
            "pin.menu.close",
            "pin.tooltip.close"
        ]
        let prev = L10n.language
        defer { L10n.language = prev }

        for lang in [AppLanguage.english, AppLanguage.simplifiedChinese] {
            L10n.language = lang
            for key in keys {
                let value = L10n.string(key)
                #expect(value != key, "Missing localization key '\(key)' for \(lang)")
                #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}
