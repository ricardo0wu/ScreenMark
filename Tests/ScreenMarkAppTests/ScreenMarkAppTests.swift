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
    var failStart: Error?
    var failStop: Error?
    var failStopWithNoFrames = false
    var microphoneDeniedOnStart = false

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

    func stop() async throws -> RecordingResult {
        stopCount += 1
        isRecording = false
        if failStopWithNoFrames { throw RecordingServiceError.noFramesCaptured }
        if let failStop { throw failStop }
        return RecordingResult(
            fileURL: URL(fileURLWithPath: "/tmp/mock.mp4"),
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

    func writeImage(pngData: Data, cgImage: CGImage, playSound: Bool) {
        writtenPNGCount += 1
    }

    func writeString(_ text: String) {
        writtenStrings.append(text)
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
}
