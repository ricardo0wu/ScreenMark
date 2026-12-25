import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore
import UniformTypeIdentifiers

/// Owns full-screen capture, interactive region capture, OCR, live mosaic snapshot refresh,
/// and pinned screenshot cards — decoupled via DI protocols for deterministic unit testing.
@MainActor
public final class CaptureWorkflowCoordinator {
    public let regionCaptureController = RegionCaptureController()
    public let pinnedScreenshotManager: PinnedScreenshotManager
    public let clotheslineManager: ClotheslineManager
    public let ocrResultController: OCRResultPanelController
    private var pendingRegionSnapshot: Task<Void, Never>?
    private weak var activeReannotatingPanel: PinnedScreenshotPanel?
    private var pinAnnotationToolbarPanel: PinAnnotationToolbarPanel?

    private let screenCapture: any ScreenCapturing
    private let textRecognizer: any TextRecognizing
    private let pasteboard: any PasteboardWriting
    private let overlayManager: OverlayWindowManager

    private let getState: () -> PresentationCoordinatorState
    private let mutateState: ((inout PresentationCoordinatorState) -> Void) -> Void
    private let getSettings: () -> AppSettings
    private let excludedWindowNumbersProvider: () -> Set<Int>
    private let capturePreviousAppFocus: () -> Void
    private let restorePreviousAppFocus: () -> Void
    private let showBanner: (String) -> Void

    public var onPinnedCountsChanged: ((Int, Int) -> Void)?
    public var onRegionRecordHandoff: ((NSScreen, Rect2D) -> Void)?

    public init(
        screenCapture: any ScreenCapturing,
        textRecognizer: any TextRecognizing,
        pasteboard: any PasteboardWriting,
        overlayManager: OverlayWindowManager,
        getState: @escaping () -> PresentationCoordinatorState,
        mutateState: @escaping ((inout PresentationCoordinatorState) -> Void) -> Void,
        getSettings: @escaping () -> AppSettings,
        excludedWindowNumbersProvider: @escaping () -> Set<Int>,
        capturePreviousAppFocus: @escaping () -> Void,
        restorePreviousAppFocus: @escaping () -> Void,
        showBanner: @escaping (String) -> Void,
        clotheslineManager: ClotheslineManager? = nil
    ) {
        self.screenCapture = screenCapture
        self.textRecognizer = textRecognizer
        self.pasteboard = pasteboard
        self.pinnedScreenshotManager = PinnedScreenshotManager(pasteboard: pasteboard)
        self.clotheslineManager = clotheslineManager ?? ClotheslineManager(pasteboard: pasteboard, createPanel: false, showBanner: showBanner)
        self.ocrResultController = OCRResultPanelController(pasteboard: pasteboard)
        self.overlayManager = overlayManager
        self.getState = getState
        self.mutateState = mutateState
        self.getSettings = getSettings
        self.excludedWindowNumbersProvider = excludedWindowNumbersProvider
        self.capturePreviousAppFocus = capturePreviousAppFocus
        self.restorePreviousAppFocus = restorePreviousAppFocus
        self.showBanner = showBanner

        pinnedScreenshotManager.onStateChanged = { [weak self] activeCount, closedCount in
            self?.onPinnedCountsChanged?(activeCount, closedCount)
        }
        pinnedScreenshotManager.onPanelCreated = { [weak self] panel in
            guard let self else { return }
            panel.pinnedView.onRequestOCR = { [weak self, weak panel] in
                guard let self, let panel else { return }
                self.runOCROnPinnedPanel(panel)
            }
            panel.pinnedView.onRequestHang = { [weak self, weak panel] in
                guard let self, let panel, !panel.pinnedView.isReannotating,
                      self.pinnedScreenshotManager.panels.contains(where: { $0 === panel }) else { return }
                let view = panel.pinnedView
                if self.clotheslineManager.hang(
                    pngData: view.pngData,
                    pixelWidth: view.cgImage.width,
                    pixelHeight: view.cgImage.height,
                    on: panel.screen
                ) {
                    view.onRequestClose?()
                }
            }
            panel.pinnedView.onRequestReannotate = { [weak self, weak panel] in
                guard let self, let panel else { return }
                self.beginPinReannotation(panel)
            }
            panel.pinnedView.onReannotationToolbarNeedsLayout = { [weak self, weak panel] in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                self.pinAnnotationToolbarPanel?.reposition(relativeTo: panel.frame)
                DispatchQueue.main.async { [weak self, weak panel] in
                    guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                    self.pinAnnotationToolbarPanel?.reposition(relativeTo: panel.frame)
                }
            }
            panel.pinnedView.onReannotationFinishRequested = { [weak self, weak panel] saveToDisk in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                self.finishActivePinReannotation(copyToClipboard: !saveToDisk, saveToDisk: saveToDisk)
            }
            panel.pinnedView.onReannotationCancelRequested = { [weak self, weak panel] in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                self.cancelActivePinReannotation()
            }
            panel.onFrameChanged = { [weak self, weak panel] in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                self.pinAnnotationToolbarPanel?.reposition(relativeTo: panel.frame)
            }
        }
        pinnedScreenshotManager.onPanelWillClose = { [weak self] panel in
            guard let self, self.activeReannotatingPanel === panel else { return }
            self.teardownPinReannotation(cancelOnPanel: true, restoreFocus: false)
        }
    }

    public var ocrWindowNumber: Int? {
        ocrResultController.windowNumber
    }

    public var pinAnnotationToolbarWindowNumber: Int? {
        guard let panel = pinAnnotationToolbarPanel, panel.isVisible else { return nil }
        return panel.windowNumber
    }

    public var isReannotatingPin: Bool {
        activeReannotatingPanel?.pinnedView.isReannotating == true
    }

    public func refreshLocalization() {
        ocrResultController.refreshLocalization()
        pinnedScreenshotManager.refreshLocalization()
        clotheslineManager.refreshLocalization()
    }

    public var clotheslineWindowNumber: Int? {
        clotheslineManager.windowNumber
    }

    public var clotheslineWindowNumbers: [Int] {
        clotheslineManager.windowNumbers
    }

    public func captureFullScreenToClipboard(saveToDisk: Bool = false, silent: Bool = false) {
        overlayManager.commitAllActiveTextFields()
        let liveMouse = Point2D(NSEvent.mouseLocation)
        guard let screen = overlayManager.screenContaining(globalPoint: liveMouse) else { return }

        let settings = getSettings()
        let state = getState()
        let shouldSave = saveToDisk || settings.autoSaveSessionScreenshots
        let hadControlsVisible = state.overlayVisibility.showFloatingToolbar || state.overlayVisibility.showShortcutsCheatsheet

        if hadControlsVisible {
            mutateState { $0.isTransientlyHiddenForFullCapture = true }
        }

        Task { @MainActor [weak self] in
            if hadControlsVisible {
                try? await Task.sleep(for: .milliseconds(35))
            }
            guard let self else { return }
            // Auto-save on exit can clear the live document while controls are fading.
            self.screenCapture.capture(
                screen: screen,
                cropRectInView: nil,
                document: state.activeDocument,
                isWhiteboard: state.isWhiteboardActive,
                settings: settings,
                excludedWindowNumbers: self.excludedWindowNumbersProvider(),
                copyToClipboard: true,
                saveToDisk: shouldSave
            ) { [weak self] result in
                guard let self else { return }
                if hadControlsVisible {
                    self.mutateState { $0.isTransientlyHiddenForFullCapture = false }
                }
                guard !silent else { return }
                switch result {
                case .success(let info):
                    let key = info.savedURL != nil ? "banner.full_screenshot_copied_and_saved" : "banner.full_screenshot_copied"
                    self.showBanner(L10n.format(key, info.pixelWidth, info.pixelHeight))
                case .failure(let error):
                    self.showBanner(L10n.format("banner.full_screenshot_failed", error.localizedDescription))
                }
            }
        }
    }

    public func beginRegionScreenshotToClipboard() {
        if getState().isRegionCaptureActive {
            if pendingRegionSnapshot != nil {
                cancelActiveRegionCaptureAndRestoreFocus()
            } else {
                regionCaptureController.cancel(notify: true)
            }
            return
        }
        overlayManager.commitAllActiveTextFields()
        if isReannotatingPin {
            finishActivePinReannotation(copyToClipboard: false, saveToDisk: false, silent: true, restoreFocus: false)
        }
        let initialState = getState()
        let wasAnnotating = initialState.isAnnotating || initialState.isWhiteboardActive
        if !wasAnnotating {
            capturePreviousAppFocus()
        }

        let hadControlsVisible = initialState.overlayVisibility.showFloatingToolbar || initialState.overlayVisibility.showShortcutsCheatsheet
        mutateState { _ = $0.beginRegionCapture() }

        let snapshotDoc = initialState.activeDocument
        let snapshotWhiteboard = initialState.isWhiteboardActive
        let snapshotSettings = getSettings()
        let excludedNums = excludedWindowNumbersProvider()
        let screens = NSScreen.screens

        pendingRegionSnapshot = Task { @MainActor [weak self] in
            if hadControlsVisible {
                try? await Task.sleep(for: .milliseconds(35))
            }
            guard let self, !Task.isCancelled, self.getState().isRegionCaptureActive else { return }

            let snapshots: [CGDirectDisplayID: CGImage]
            var firstError: Error?
            do {
                snapshots = try await self.screenCapture.captureDisplaySnapshots(
                    for: screens,
                    document: snapshotDoc,
                    isWhiteboard: snapshotWhiteboard,
                    settings: snapshotSettings,
                    excludedWindowNumbers: excludedNums
                )
            } catch {
                snapshots = [:]
                firstError = error
            }

            guard !Task.isCancelled, self.getState().isRegionCaptureActive else { return }
            self.pendingRegionSnapshot = nil
            guard NSScreen.screens.contains(where: { snapshots[$0.displayID] != nil }) else {
                self.cancelActiveRegionCaptureAndRestoreFocus()
                let msg = firstError?.localizedDescription ?? L10n.string("banner.region_capture_unavailable")
                self.showBanner(L10n.format("banner.region_capture_failed", msg))
                return
            }

            self.regionCaptureController.begin(
                snapshots: snapshots,
                settings: snapshotSettings
            ) { [weak self] action in
                self?.handleRegionCaptureAction(action)
            } onCancelled: { [weak self] in
                self?.cancelActiveRegionCaptureAndRestoreFocus()
            }
        }
    }

    public func refreshLiveMosaicSnapshots() {
        let excludedNums = excludedWindowNumbersProvider()
        let screens = NSScreen.screens
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let snapshots = try? await self.screenCapture.captureDisplaySnapshots(
                for: screens,
                document: nil,
                isWhiteboard: false,
                settings: nil,
                excludedWindowNumbers: excludedNums
            ), !snapshots.isEmpty {
                self.overlayManager.setLiveMosaicSnapshots(snapshots)
            }
        }
    }

    public func closeAllPinnedScreenshots() {
        pinnedScreenshotManager.closeAll()
        let shortcut = getSettings().shortcut(for: .restoreClosedPin).displayString
        showBanner(L10n.format("banner.closed_all_pins", shortcut))
    }

    public func restoreLastClosedPinnedScreenshot() {
        if pinnedScreenshotManager.restoreLastClosed(onStatusMessage: { [weak self] msg in
            self?.showBanner(msg)
        }) {
            showBanner(L10n.string("banner.restored_pin"))
        } else {
            showBanner(L10n.string("banner.no_closed_pins"))
        }
    }

    public func closeTopmostPin() {
        if pinnedScreenshotManager.closeTopmost() {
            showBanner(L10n.string("banner.closed_topmost_pin"))
        }
    }

    public func toggleAllPinsVisibility() {
        if !pinnedScreenshotManager.allPinsHidden && isReannotatingPin {
            finishActivePinReannotation(copyToClipboard: false, saveToDisk: false, silent: true, restoreFocus: false)
        }
        pinnedScreenshotManager.toggleAllVisibility()
        let key = pinnedScreenshotManager.allPinsHidden ? "banner.pins_hidden" : "banner.pins_shown"
        showBanner(L10n.string(key))
    }

    public func exportBeautified(image: CGImage, pngData: Data, settings: AppSettings) {
        guard let beautified = BeautifyRenderService.renderPNG(from: image, settings: settings) else {
            showBanner(L10n.string("banner.beautify_failed"))
            return
        }
        pasteboard.writeImage(pngData: beautified, cgImage: image, playSound: true)
        showBanner(L10n.string("banner.beautify_copied"))
    }

    public func runOCROnPinnedPanel(_ panel: PinnedScreenshotPanel) {
        let image = panel.pinnedView.cgImage
        let anchor = panel.frame
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main ?? NSScreen.screens.first!
        showBanner(L10n.string("banner.ocr_recognizing"))
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.textRecognizer.recognizeText(in: image)
                self.ocrResultController.show(result: result, nearScreenRect: anchor, on: screen)
                self.showBanner(L10n.format("banner.ocr_completed", result.characterCount))
            } catch {
                self.showBanner(error.localizedDescription)
            }
        }
    }

    public func beginPinReannotation(_ panel: PinnedScreenshotPanel) {
        if let current = activeReannotatingPanel, current !== panel {
            finishActivePinReannotation(copyToClipboard: false, saveToDisk: false, silent: true, restoreFocus: false)
        }
        if activeReannotatingPanel === panel, panel.pinnedView.isReannotating {
            panel.orderFrontRegardless()
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(panel.pinnedView)
            pinAnnotationToolbarPanel?.reposition(relativeTo: panel.frame)
            pinAnnotationToolbarPanel?.orderFrontRegardless()
            return
        }

        capturePreviousAppFocus()

        let settings = getSettings()
        let currentTool = getState().activeTool
        let initialTool: DrawingTool = (currentTool == .select || currentTool == .eraser) ? .freehand : currentTool
        let toolbarModel = RegionToolbarModel(settings: settings)

        activeReannotatingPanel = panel
        panel.pinnedView.beginReannotation(
            settings: settings,
            initialTool: initialTool,
            toolbarModel: toolbarModel
        )

        let toolbar = PinAnnotationToolbarPanel(
            model: toolbarModel,
            onSelectTool: { [weak self, weak panel] tool in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                panel.pinnedView.selectReannotationTool(tool)
            },
            onStyleChanged: { [weak self, weak panel] updateSize, updateColor in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                panel.pinnedView.handleReannotationStyleChanged(updateSize: updateSize, updateColor: updateColor)
            },
            onUndo: { [weak self, weak panel] in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                panel.pinnedView.undoReannotation()
            },
            onRedo: { [weak self, weak panel] in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                panel.pinnedView.redoReannotation()
            },
            onCancel: { [weak self, weak panel] in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                self.cancelActivePinReannotation()
            },
            onSave: { [weak self, weak panel] in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                self.finishActivePinReannotation(copyToClipboard: false, saveToDisk: true)
            },
            onDone: { [weak self, weak panel] in
                guard let self, let panel, self.activeReannotatingPanel === panel else { return }
                self.finishActivePinReannotation(copyToClipboard: true, saveToDisk: false)
            }
        )
        pinAnnotationToolbarPanel?.orderOut(nil)
        pinAnnotationToolbarPanel = toolbar
        toolbar.reposition(relativeTo: panel.frame)

        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.pinnedView)
        toolbar.orderFrontRegardless()

        showBanner(L10n.string("pin.status.reannotate"))
    }

    @discardableResult
    public func finishActivePinReannotation(
        copyToClipboard: Bool = true,
        saveToDisk: Bool = false,
        silent: Bool = false,
        restoreFocus: Bool = true
    ) -> Bool {
        guard let panel = activeReannotatingPanel else { return false }
        let applied = panel.pinnedView.applyReannotation(copyToClipboard: copyToClipboard)
        teardownPinReannotation(cancelOnPanel: false, restoreFocus: restoreFocus && !saveToDisk)
        if applied {
            if saveToDisk {
                panel.pinnedView.saveAsPNG()
            } else if !silent {
                showBanner(L10n.string("pin.status.reannotate_applied"))
            }
        }
        return applied
    }

    public func cancelActivePinReannotation(silent: Bool = false) {
        guard activeReannotatingPanel != nil else { return }
        teardownPinReannotation(cancelOnPanel: true, restoreFocus: true)
        if !silent {
            showBanner(L10n.string("pin.status.reannotate_cancelled"))
        }
    }

    private func teardownPinReannotation(cancelOnPanel: Bool, restoreFocus: Bool) {
        let panel = activeReannotatingPanel
        activeReannotatingPanel = nil
        if cancelOnPanel {
            panel?.pinnedView.cancelReannotation()
        }
        pinAnnotationToolbarPanel?.orderOut(nil)
        pinAnnotationToolbarPanel = nil
        if restoreFocus {
            restorePreviousAppFocus()
        }
    }

    // MARK: - Region actions

    public func handleRegionCaptureAction(_ action: RegionCaptureAction) {
        switch action {
        case .copy(let screen, let rect, let snapshot, let items):
            let currentSettings = getSettings()
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performCopyAction(
                    screen: screen,
                    rect: rect,
                    snapshot: snapshot,
                    items: items,
                    settings: currentSettings
                )
            }

        case .pin(let screen, let rect, let snapshot, let items):
            let currentSettings = getSettings()
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performPinAction(
                    screen: screen,
                    rect: rect,
                    snapshot: snapshot,
                    items: items,
                    settings: currentSettings
                )
            }

        case .hang(let screen, let rect, let snapshot, let items):
            let currentSettings = getSettings()
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performHangAction(
                    screen: screen,
                    rect: rect,
                    snapshot: snapshot,
                    items: items,
                    settings: currentSettings
                )
            }

        case .save(let screen, let rect, let snapshot, let items):
            let currentSettings = getSettings()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            panel.nameFieldStringValue = "ScreenMark_\(formatter.string(from: Date())).png"
            let dirPath = (currentSettings.screenshotDirectoryPath as NSString).expandingTildeInPath
            panel.directoryURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, let url = panel.url else {
                cancelActiveRegionCaptureAndRestoreFocus()
                return
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performSaveAction(
                    screen: screen,
                    rect: rect,
                    snapshot: snapshot,
                    items: items,
                    settings: currentSettings,
                    url: url
                )
            }

        case .ocr(let screen, let rect, let snapshot):
            let pixelRect = GeometryEngine.pixelCropRect(
                forAppKitRect: rect,
                inScreenSize: screen.frame.size,
                scale: Double(screen.backingScaleFactor)
            )
            guard pixelRect.width >= 2, pixelRect.height >= 2,
                  let cropped = snapshot.cropping(to: pixelRect) else {
                cancelActiveRegionCaptureAndRestoreFocus()
                showBanner(L10n.string("banner.ocr_invalid_region"))
                return
            }
            let anchorScreenRect = NSRect(
                x: screen.frame.origin.x + rect.minX,
                y: screen.frame.origin.y + rect.minY,
                width: rect.width,
                height: rect.height
            )
            showBanner(L10n.string("banner.ocr_recognizing"))
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let result = try await self.textRecognizer.recognizeText(in: cropped)
                    self.finishActiveRegionCapture(restoreFocusWhenDone: false)
                    self.ocrResultController.show(result: result, nearScreenRect: anchorScreenRect, on: screen)
                    self.showBanner(L10n.format("banner.ocr_completed", result.characterCount))
                } catch {
                    self.cancelActiveRegionCaptureAndRestoreFocus()
                    self.showBanner(error.localizedDescription)
                }
            }

        case .record(let screen, let rect):
            regionCaptureController.cancel(notify: false)
            finishActiveRegionCapture(restoreFocusWhenDone: false)
            onRegionRecordHandoff?(screen, rect)
        }
    }

    public func performCopyAction(
        screen: NSScreen,
        rect: Rect2D,
        snapshot: CGImage,
        items: [AnnotationItem],
        settings: AppSettings
    ) async {
        do {
            let info = try await screenCapture.composeFromSnapshot(
                snapshotImage: snapshot,
                screenSize: screen.frame.size,
                scale: screen.backingScaleFactor,
                cropRectInView: rect,
                items: items,
                settings: settings,
                copyToClipboard: true,
                saveToDisk: settings.autoSaveSessionScreenshots,
                explicitSaveURL: nil
            )
            finishActiveRegionCapture(restoreFocusWhenDone: true)
            let key = info.savedURL != nil ? "banner.region_copied_and_saved" : "banner.region_copied"
            showBanner(L10n.format(key, info.pixelWidth, info.pixelHeight))
            let codes = await BarcodeDetectionService.detectBarcodes(in: info.cgImage)
            if let primary = BarcodePayloadParser.primaryPayload(from: codes) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(primary.payload, forType: .string)
                showBanner(L10n.format("banner.barcode_detected", primary.payload))
            }
        } catch {
            cancelActiveRegionCaptureAndRestoreFocus()
            showBanner(L10n.format("banner.region_capture_failed", error.localizedDescription))
        }
    }

    public func performHangAction(
        screen: NSScreen,
        rect: Rect2D,
        snapshot: CGImage,
        items: [AnnotationItem],
        settings: AppSettings
    ) async {
        do {
            let info = try await screenCapture.composeFromSnapshot(
                snapshotImage: snapshot,
                screenSize: screen.frame.size,
                scale: screen.backingScaleFactor,
                cropRectInView: rect,
                items: items,
                settings: settings,
                copyToClipboard: false,
                saveToDisk: false,
                explicitSaveURL: nil
            )
            finishActiveRegionCapture(restoreFocusWhenDone: true)
            clotheslineManager.hang(
                pngData: info.pngData,
                pixelWidth: info.pixelWidth,
                pixelHeight: info.pixelHeight,
                on: screen
            )
        } catch {
            cancelActiveRegionCaptureAndRestoreFocus()
            showBanner(L10n.format("banner.region_capture_failed", error.localizedDescription))
        }
    }

    public func performPinAction(
        screen: NSScreen,
        rect: Rect2D,
        snapshot: CGImage,
        items: [AnnotationItem],
        settings: AppSettings
    ) async {
        do {
            let info = try await screenCapture.composeFromSnapshot(
                snapshotImage: snapshot,
                screenSize: screen.frame.size,
                scale: screen.backingScaleFactor,
                cropRectInView: rect,
                items: items,
                settings: settings,
                copyToClipboard: true,
                saveToDisk: settings.autoSaveSessionScreenshots,
                explicitSaveURL: nil
            )
            finishActiveRegionCapture(restoreFocusWhenDone: true)
            let pinScreenRect = NSRect(
                x: screen.frame.origin.x + rect.minX,
                y: screen.frame.origin.y + rect.minY,
                width: rect.width,
                height: rect.height
            )
            pinnedScreenshotManager.pin(
                cgImage: info.cgImage,
                pngData: info.pngData,
                atScreenRect: pinScreenRect
            ) { [weak self] msg in
                self?.showBanner(msg)
            }
            let key = info.savedURL != nil ? "banner.region_pinned_and_saved" : "banner.region_pinned"
            showBanner(L10n.format(key, info.pixelWidth, info.pixelHeight))
        } catch {
            cancelActiveRegionCaptureAndRestoreFocus()
            showBanner(L10n.format("banner.region_pin_failed", error.localizedDescription))
        }
    }

    public func performSaveAction(
        screen: NSScreen,
        rect: Rect2D,
        snapshot: CGImage,
        items: [AnnotationItem],
        settings: AppSettings,
        url: URL
    ) async {
        do {
            let info = try await screenCapture.composeFromSnapshot(
                snapshotImage: snapshot,
                screenSize: screen.frame.size,
                scale: screen.backingScaleFactor,
                cropRectInView: rect,
                items: items,
                settings: settings,
                copyToClipboard: true,
                saveToDisk: false,
                explicitSaveURL: url
            )
            finishActiveRegionCapture(restoreFocusWhenDone: true)
            showBanner(L10n.format("banner.png_saved_and_copied", info.pixelWidth, info.pixelHeight))
        } catch {
            cancelActiveRegionCaptureAndRestoreFocus()
            showBanner(L10n.format("banner.png_save_failed", error.localizedDescription))
        }
    }

    private func finishActiveRegionCapture(restoreFocusWhenDone: Bool) {
        let settings = getSettings()
        var ctx: SuspendedCaptureContext?
        mutateState { state in
            ctx = state.finishRegionCapture(settings: settings)
        }
        if let ctx, ctx.wasAnnotating && settings.autoFinishAnnotationAfterRegionCapture {
            overlayManager.clearLiveMosaicSnapshots()
            if restoreFocusWhenDone {
                restorePreviousAppFocus()
            }
        } else if restoreFocusWhenDone {
            restoreFocusForCurrentState(wasAnnotating: ctx?.wasAnnotating ?? false)
        }
    }

    public func cancelActiveRegionCaptureAndRestoreFocus() {
        pendingRegionSnapshot?.cancel()
        pendingRegionSnapshot = nil
        var ctx: SuspendedCaptureContext?
        mutateState { state in
            ctx = state.cancelRegionCapture()
        }
        restoreFocusForCurrentState(wasAnnotating: ctx?.wasAnnotating ?? false)
    }

    private func restoreFocusForCurrentState(wasAnnotating: Bool) {
        let state = getState()
        if !wasAnnotating {
            restorePreviousAppFocus()
        } else if state.shouldCaptureMouseForAnnotation {
            overlayManager.focusActiveAnnotationPanel(activate: true)
        } else {
            restorePreviousAppFocus()
        }
    }
}
