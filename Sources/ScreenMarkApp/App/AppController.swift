import AppKit
import Combine
import Foundation
import ScreenMarkCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class AppController: ObservableObject, AnnotationCanvasDelegate {
    @Published public var settings: AppSettings {
        didSet {
            guard oldValue != settings else { return }
            handleSettingsChanged(from: oldValue, to: settings)
        }
    }

    @Published public var state: PresentationCoordinatorState = PresentationCoordinatorState() {
        didSet {
            syncAllOverlays()
            onStateUpdated?()
        }
    }

    @Published public var statusBannerMessage: String?
    @Published public var hotKeyConflicts: Set<GlobalHotKeyAction> = []
    @Published public var pinnedScreenshotCount: Int = 0
    @Published public var closedPinnedScreenshotCount: Int = 0

    public var onStateUpdated: (() -> Void)?

    private let hotKeyService = GlobalHotKeyService()
    private let mouseTracker = MouseTrackerService()
    private let magnifierCapture = MagnifierCaptureService()
    private let regionCaptureController = RegionCaptureController()
    private let pinnedScreenshotManager = PinnedScreenshotManager()
    private let ocrResultController = OCRResultPanelController()
    private var overlayManager: OverlayWindowManager!
    private var floatingToolbar: FloatingToolbarPanel?
    private var shortcutsPanel: ShortcutsOverlayPanel?
    private var toastPanel: NSPanel?
    private var preferencesWindow: NSWindow?
    private var previousFrontmostApp: NSRunningApplication?
    private var isRegionCaptureActive: Bool = false
    private var lastEscapeToggleTime: TimeInterval = 0
    private nonisolated(unsafe) var preferencesWindowObservers: [NSObjectProtocol] = []
    private nonisolated(unsafe) var animationTimer: Timer?
    private nonisolated(unsafe) var bannerClearTask: Task<Void, Never>?
    private nonisolated(unsafe) var settingsSaveTask: Task<Void, Never>?
    private var hasUnsavedSettingsChanges: Bool = false

    public var currentSettings: AppSettings { settings }
    public var currentState: PresentationCoordinatorState { state }

    public init() {
        let loadedSettings = AppSettings.load()
        L10n.language = loadedSettings.language
        self.settings = loadedSettings
        self.overlayManager = OverlayWindowManager(canvasDelegate: self)
        self.overlayManager.onScreensChanged = { [weak self] in
            self?.syncAllOverlays()
        }

        self.floatingToolbar = FloatingToolbarPanel(controller: self)
        self.shortcutsPanel = ShortcutsOverlayPanel(controller: self)

        bindServices()
        pinnedScreenshotManager.onStateChanged = { [weak self] activeCount, closedCount in
            self?.pinnedScreenshotCount = activeCount
            self?.closedPinnedScreenshotCount = closedCount
        }
        hotKeyConflicts = hotKeyService.registerAll(from: settings)
        updateMouseTrackingAndMonitors()
    }

    deinit {
        animationTimer?.invalidate()
        bannerClearTask?.cancel()
        settingsSaveTask?.cancel()
        for observer in preferencesWindowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func flushSettingsSave() {
        settingsSaveTask?.cancel()
        settingsSaveTask = nil
        if hasUnsavedSettingsChanges {
            hasUnsavedSettingsChanges = false
            settings.save()
        }
    }

    private func scheduleSettingsSave() {
        hasUnsavedSettingsChanges = true
        settingsSaveTask?.cancel()
        settingsSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.flushSettingsSave()
        }
    }

    private func handleSettingsChanged(from old: AppSettings, to new: AppSettings) {
        scheduleSettingsSave()

        if old.language != new.language {
            L10n.language = new.language
            preferencesWindow?.title = L10n.string("preferences.window.title")
            ocrResultController.refreshLocalization()
            pinnedScreenshotManager.refreshLocalization()
            overlayManager.refreshAnnotationCanvases()
        }

        if old.shortcuts != new.shortcuts {
            hotKeyConflicts = hotKeyService.registerAll(from: new)
        }

        if old.launchAtLogin != new.launchAtLogin {
            PermissionsService.shared.setLaunchAtLogin(new.launchAtLogin)
        }

        let monitorsChanged =
            old.passThroughModifier != new.passThroughModifier ||
            old.cursorClickAnimationEnabled != new.cursorClickAnimationEnabled ||
            old.cursorTriggerMode != new.cursorTriggerMode
        if monitorsChanged {
            if new.passThroughModifier == .disabled && state.isTemporaryPassThroughHeld {
                state.isTemporaryPassThroughHeld = false
            }
            updateMouseTrackingAndMonitors()
        }

        let annotationAppearanceChanged =
            old.whiteboardTheme != new.whiteboardTheme ||
            old.whiteboardCustomColor != new.whiteboardCustomColor ||
            old.whiteboardOpacity != new.whiteboardOpacity ||
            old.whiteboardPattern != new.whiteboardPattern ||
            old.shapeFillOpacity != new.shapeFillOpacity ||
            old.highlighterOpacity != new.highlighterOpacity ||
            old.autoEraseEnabled != new.autoEraseEnabled ||
            old.autoEraseDelaySeconds != new.autoEraseDelaySeconds
        if annotationAppearanceChanged && (state.isAnnotating || state.isWhiteboardActive || !state.screenDocument.isEmpty) {
            overlayManager.refreshAnnotationCanvases()
        }

        let cursorAppearanceChanged =
            old.cursorShape != new.cursorShape ||
            old.cursorColor != new.cursorColor ||
            old.cursorBorderColor != new.cursorBorderColor ||
            old.cursorSize != new.cursorSize ||
            old.cursorOpacity != new.cursorOpacity ||
            old.cursorBorderWidth != new.cursorBorderWidth ||
            old.cursorTriggerMode != new.cursorTriggerMode ||
            old.cursorClickAnimationEnabled != new.cursorClickAnimationEnabled ||
            old.cursorIdleFadeDelay != new.cursorIdleFadeDelay ||
            old.spotlightShape != new.spotlightShape ||
            old.spotlightRadius != new.spotlightRadius ||
            old.spotlightDimOpacity != new.spotlightDimOpacity ||
            old.spotlightFeather != new.spotlightFeather ||
            old.zoomLevel != new.zoomLevel ||
            old.zoomLensSize != new.zoomLensSize ||
            old.zoomShape != new.zoomShape ||
            old.zoomShowCrosshair != new.zoomShowCrosshair
        if cursorAppearanceChanged && state.anyCursorEffectActive {
            pushCursorEffectsFrame(
                globalCursor: mouseTracker.currentGlobalLocation,
                now: Date().timeIntervalSinceReferenceDate,
                forceRedraw: true
            )
        }
    }

    public func suspendGlobalHotKeys() {
        hotKeyService.suspend()
    }

    public func resumeGlobalHotKeys() {
        hotKeyConflicts = hotKeyService.resume()
    }

    private func bindServices() {
        hotKeyService.onAction = { [weak self] action in
            self?.handleGlobalAction(action)
        }

        hotKeyService.onDynamicEscapePressed = { [weak self] in
            self?.handleDynamicEscapePressed()
        }

        mouseTracker.onMouseTick = { [weak self] loc, now in
            self?.handleMouseTick(globalCursor: loc, now: now)
        }

        mouseTracker.onClick = { [weak self] loc in
            guard let self else { return }
            self.handleMouseTick(globalCursor: loc, now: Date().timeIntervalSinceReferenceDate)
        }

        mouseTracker.onModifierFlagsChanged = { [weak self] flags in
            self?.handleModifierFlagsChanged(flags)
        }
    }

    private func syncAutoEraseTimer() {
        let needsTimer = state.activeDocument.hasAutoErasingItems
        if needsTimer && animationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.tickAutoErase()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            animationTimer = timer
        } else if !needsTimer, let existing = animationTimer {
            existing.invalidate()
            animationTimer = nil
        }
    }

    private func tickAutoErase() {
        guard state.activeDocument.hasAutoErasingItems else {
            syncAutoEraseTimer()
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        _ = state.activeDocument.pruneExpired(at: now)
        overlayManager.refreshAnnotationCanvases()
        syncAutoEraseTimer()
    }

    private func handleModifierFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        guard state.isAnnotating || state.isWhiteboardActive else { return }
        switch settings.passThroughModifier {
        case .fnKey:
            let held = flags.contains(.function)
            if state.isTemporaryPassThroughHeld != held {
                state.isTemporaryPassThroughHeld = held
            }
        case .capsLock:
            let locked = flags.contains(.capsLock)
            if state.isTemporaryPassThroughHeld != locked {
                state.isTemporaryPassThroughHeld = locked
            }
        case .disabled:
            if state.isTemporaryPassThroughHeld {
                state.isTemporaryPassThroughHeld = false
            }
        }
    }

    private func handleMouseTick(globalCursor: Point2D, now: TimeInterval) {
        guard state.anyCursorEffectActive else { return }

        if state.isZoomActive, let screen = overlayManager.screenContaining(globalPoint: globalCursor) {
            magnifierCapture.requestFrame(
                atGlobalCursor: globalCursor,
                on: screen,
                lensSize: settings.zoomLensSize,
                zoomLevel: settings.zoomLevel
            ) { [weak self] in
                guard let self else { return }
                let updateNow = Date().timeIntervalSinceReferenceDate
                self.pushCursorEffectsFrame(globalCursor: self.mouseTracker.currentGlobalLocation, now: updateNow)
            }
        }

        pushCursorEffectsFrame(globalCursor: globalCursor, now: now)
    }

    private func pushCursorEffectsFrame(globalCursor: Point2D, now: TimeInterval, forceRedraw: Bool = false) {
        let alpha = mouseTracker.cursorHighlightAlpha(settings: settings, now: now)
        overlayManager.updateCursorEffects(
            state: state,
            settings: settings,
            globalCursor: globalCursor,
            highlightAlpha: alpha,
            ripples: mouseTracker.activeRipples,
            magnifierImage: magnifierCapture.latestImage,
            now: now,
            forceRedraw: forceRedraw
        )
    }

    // MARK: - Global Actions

    public func handleGlobalAction(_ action: GlobalHotKeyAction) {
        switch action {
        case .toggleAnnotate:
            toggleAnnotation(showControls: settings.showFloatingToolbarByDefault)
        case .toggleAnnotateWithoutControls:
            toggleAnnotation(showControls: false)
        case .toggleCursorHighlight:
            toggleCursorHighlight()
        case .toggleSpotlight:
            toggleSpotlight()
        case .toggleZoom:
            toggleZoom()
        case .toggleWhiteboard:
            toggleWhiteboard()
        case .toggleInteractivePassThrough:
            toggleInteractivePassThrough()
        case .decreaseEffectSize:
            adjustEffectSize(delta: -16.0)
        case .increaseEffectSize:
            adjustEffectSize(delta: 16.0)
        case .captureFullScreen:
            captureFullScreenToClipboard()
        case .captureRegion:
            beginRegionScreenshotToClipboard()
        case .restoreClosedPin:
            restoreLastClosedPinnedScreenshot()
        }
    }

    public func toggleAnnotation(showControls: Bool) {
        let wasAnnotating = state.isAnnotating
        if wasAnnotating {
            overlayManager.commitAllActiveTextFields()
            if settings.autoSaveSessionScreenshots && !state.activeDocument.isEmpty {
                saveScreenshot(silent: true)
            }
            state.toggleAnnotation(showControls: showControls, settings: settings)
            overlayManager.clearLiveMosaicSnapshots()
            restorePreviousAppFocus()
        } else {
            capturePreviousAppFocus()
            NSApp.activate(ignoringOtherApps: true)
            state.toggleAnnotation(showControls: showControls, settings: settings)
            overlayManager.focusActiveAnnotationPanel()
        }
    }

    public func toggleCursorHighlight() {
        state.isCursorHighlightActive.toggle()
        updateMouseTrackingAndMonitors()
    }

    public func toggleSpotlight() {
        state.isSpotlightActive.toggle()
        updateMouseTrackingAndMonitors()
    }

    public func toggleZoom() {
        let turningOn = !state.isZoomActive
        if turningOn && !PermissionsService.shared.hasScreenRecordingPermission {
            PermissionsService.shared.requestScreenRecordingPermission()
            showBanner(L10n.string("banner.zoom_permission_required"))
        }
        state.isZoomActive = turningOn
        if !turningOn {
            magnifierCapture.reset()
        }
        updateMouseTrackingAndMonitors()
    }

    public func toggleWhiteboard() {
        overlayManager.commitAllActiveTextFields()
        let wasCapturing = state.shouldCaptureMouseForAnnotation
        if !wasCapturing && !state.isWhiteboardActive {
            capturePreviousAppFocus()
        }
        state.toggleWhiteboard(settings: settings)
        if state.shouldCaptureMouseForAnnotation {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func enterInteractivePassThrough() {
        guard state.isAnnotating || state.isWhiteboardActive else { return }
        if !state.isInteractivePassThrough {
            lastEscapeToggleTime = ProcessInfo.processInfo.systemUptime
            toggleInteractivePassThrough()
        }
    }

    public func toggleInteractivePassThrough() {
        guard state.isAnnotating || state.isWhiteboardActive else { return }
        let enteringPassThrough = !state.isInteractivePassThrough
        if !enteringPassThrough {
            capturePreviousAppFocus()
            NSApp.activate(ignoringOtherApps: true)
        }
        state.isInteractivePassThrough = enteringPassThrough
        if state.effectivePassThrough {
            restorePreviousAppFocus()
        } else {
            overlayManager.focusActiveAnnotationPanel()
        }
        showBanner(
            state.isInteractivePassThrough
                ? L10n.string("banner.pass_through_enabled")
                : L10n.string("banner.pass_through_disabled")
        )
    }

    private func handleDynamicEscapePressed() {
        guard state.isAnnotating || state.isWhiteboardActive else { return }
        if state.isShortcutsCheatsheetVisible {
            state.isShortcutsCheatsheetVisible = false
            return
        }
        guard state.isInteractivePassThrough else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastEscapeToggleTime >= 0.08 else { return }
        lastEscapeToggleTime = now
        toggleInteractivePassThrough()
    }

    private func syncDynamicEscapeHotKey() {
        let prefsIsKey = (preferencesWindow?.isVisible == true) && (preferencesWindow?.isKeyWindow == true)
        let shouldEnable = state.shouldInterceptGlobalEscapeForPassThrough && !isRegionCaptureActive && !prefsIsKey
        hotKeyService.setDynamicEscapeHotKeyEnabled(shouldEnable)
    }

    private func capturePreviousAppFocus() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }
    }

    private func restorePreviousAppFocus() {
        guard let app = previousFrontmostApp, !app.isTerminated else { return }
        app.activate()
    }

    public func adjustEffectSize(delta: Double) {
        let affectsAnnotationSize = !state.anyCursorEffectActive && (state.isAnnotating || state.isWhiteboardActive)
        var updated = settings
        state.adjustEffectSize(delta: delta, settings: &updated)
        settings = updated
        if affectsAnnotationSize {
            overlayManager.syncActiveEditorsAndSelection(
                settings: settings,
                colorStyle: .solid(settings.activeSolidColor),
                updateSize: true,
                updateColor: false
            )
        }
    }

    public func toggleAutoErase() {
        settings.autoEraseEnabled.toggle()
        showBanner(
            settings.autoEraseEnabled
                ? L10n.format("banner.auto_erase_enabled", settings.autoEraseDelaySeconds)
                : L10n.string("banner.auto_erase_disabled")
        )
    }

    public func saveScreenshot(silent: Bool = false) {
        captureFullScreenToClipboard(saveToDisk: true, silent: silent)
    }

    private func excludedControlWindowNumbers() -> Set<Int> {
        var nums = overlayManager.overlayWindowNumbers
        if let n = floatingToolbar?.windowNumber { nums.insert(n) }
        if let n = shortcutsPanel?.windowNumber { nums.insert(n) }
        if let n = toastPanel?.windowNumber { nums.insert(n) }
        if let n = preferencesWindow?.windowNumber { nums.insert(n) }
        if let n = ocrResultController.windowNumber { nums.insert(n) }
        return nums
    }

    public func captureFullScreenToClipboard(saveToDisk: Bool = false, silent: Bool = false) {
        overlayManager.commitAllActiveTextFields()
        let liveMouse = Point2D(NSEvent.mouseLocation)
        guard let screen = overlayManager.screenContaining(globalPoint: liveMouse) else { return }

        let shouldSave = saveToDisk || settings.autoSaveSessionScreenshots
        let wasToolbarVisible = (state.isAnnotating || state.isWhiteboardActive) && state.showFloatingToolbar
        let wasShortcutsVisible = state.isShortcutsCheatsheetVisible

        if wasToolbarVisible { floatingToolbar?.setVisible(false, on: screen) }
        if wasShortcutsVisible { shortcutsPanel?.setVisible(false, on: screen) }

        Task { @MainActor [weak self] in
            if wasToolbarVisible || wasShortcutsVisible {
                try? await Task.sleep(for: .milliseconds(35))
            }
            guard let self else { return }
            ScreenshotService.shared.capture(
                screen: screen,
                cropRectInView: nil,
                document: self.state.activeDocument,
                isWhiteboard: self.state.isWhiteboardActive,
                settings: self.settings,
                excludedWindowNumbers: self.excludedControlWindowNumbers(),
                copyToClipboard: true,
                saveToDisk: shouldSave
            ) { [weak self] result in
                guard let self else { return }
                if wasToolbarVisible { self.floatingToolbar?.setVisible(true, on: screen) }
                if wasShortcutsVisible { self.shortcutsPanel?.setVisible(true, on: screen) }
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
        if isRegionCaptureActive {
            regionCaptureController.cancel(notify: true)
            return
        }
        overlayManager.commitAllActiveTextFields()
        let wasAnnotating = state.isAnnotating || state.isWhiteboardActive
        let wasToolbarVisible = wasAnnotating && state.showFloatingToolbar
        let wasShortcutsVisible = state.isShortcutsCheatsheetVisible
        if !wasAnnotating {
            capturePreviousAppFocus()
        }

        floatingToolbar?.setVisible(false, on: nil)
        shortcutsPanel?.setVisible(false, on: nil)
        isRegionCaptureActive = true
        syncDynamicEscapeHotKey()

        let snapshotDoc = self.state.activeDocument
        let snapshotWhiteboard = self.state.isWhiteboardActive
        let snapshotSettings = self.settings
        let excludedNums = self.excludedControlWindowNumbers()
        let screens = NSScreen.screens

        Task { @MainActor [weak self] in
            if wasToolbarVisible || wasShortcutsVisible {
                try? await Task.sleep(for: .milliseconds(35))
            }
            guard let self, self.isRegionCaptureActive else { return }

            let snapshots: [CGDirectDisplayID: CGImage]
            var firstError: Error?
            do {
                snapshots = try await ScreenshotService.shared.captureDisplaySnapshots(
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

            guard self.isRegionCaptureActive else { return }
            guard !snapshots.isEmpty else {
                self.isRegionCaptureActive = false
                self.syncDynamicEscapeHotKey()
                let currentScreen = self.overlayManager.screenContaining(globalPoint: Point2D(NSEvent.mouseLocation))
                self.restoreOverlaysAfterRegionCapture(
                    wasAnnotating: wasAnnotating,
                    wasToolbarVisible: wasToolbarVisible,
                    wasShortcutsVisible: wasShortcutsVisible,
                    screen: currentScreen
                )
                let msg = firstError?.localizedDescription ?? L10n.string("banner.region_capture_unavailable")
                self.showBanner(L10n.format("banner.region_capture_failed", msg))
                return
            }

            self.regionCaptureController.begin(
                snapshots: snapshots,
                settings: snapshotSettings
            ) { [weak self] action in
                guard let self else { return }
                self.isRegionCaptureActive = false
                self.syncDynamicEscapeHotKey()
                self.handleRegionCaptureAction(
                    action,
                    wasAnnotating: wasAnnotating,
                    wasToolbarVisible: wasToolbarVisible,
                    wasShortcutsVisible: wasShortcutsVisible,
                    snapshotWhiteboard: snapshotWhiteboard
                )
            } onCancelled: { [weak self] in
                guard let self else { return }
                self.isRegionCaptureActive = false
                self.syncDynamicEscapeHotKey()
                let currentScreen = self.overlayManager.screenContaining(globalPoint: Point2D(NSEvent.mouseLocation))
                self.restoreOverlaysAfterRegionCapture(
                    wasAnnotating: wasAnnotating,
                    wasToolbarVisible: wasToolbarVisible,
                    wasShortcutsVisible: wasShortcutsVisible,
                    screen: currentScreen
                )
            }
        }
    }

    private func restoreOverlaysAfterRegionCapture(
        wasAnnotating: Bool,
        wasToolbarVisible: Bool,
        wasShortcutsVisible: Bool,
        screen: NSScreen?
    ) {
        if wasToolbarVisible {
            floatingToolbar?.setVisible(true, on: screen)
        }
        if wasShortcutsVisible {
            shortcutsPanel?.setVisible(true, on: screen)
        }
        if !wasAnnotating {
            restorePreviousAppFocus()
        } else if state.shouldCaptureMouseForAnnotation {
            NSApp.activate(ignoringOtherApps: true)
            overlayManager.focusActiveAnnotationPanel()
        } else {
            restorePreviousAppFocus()
        }
    }

    private func finishAnnotationAfterCaptureIfNeeded(
        wasAnnotating: Bool,
        wasToolbarVisible: Bool,
        wasShortcutsVisible: Bool,
        snapshotWhiteboard: Bool,
        screen: NSScreen,
        restoreFocusWhenDone: Bool
    ) {
        if wasAnnotating && settings.autoFinishAnnotationAfterRegionCapture {
            if snapshotWhiteboard {
                state.whiteboardDocument.clear()
            } else {
                state.screenDocument.clear()
            }
            state.isAnnotating = false
            state.isWhiteboardActive = false
            state.isInteractivePassThrough = false
            state.isTemporaryPassThroughHeld = false
            state.isShortcutsCheatsheetVisible = false
            overlayManager.clearLiveMosaicSnapshots()
            if restoreFocusWhenDone { restorePreviousAppFocus() }
        } else {
            if wasToolbarVisible { floatingToolbar?.setVisible(true, on: screen) }
            if wasShortcutsVisible { shortcutsPanel?.setVisible(true, on: screen) }
            if wasAnnotating {
                if restoreFocusWhenDone {
                    if state.shouldCaptureMouseForAnnotation {
                        NSApp.activate(ignoringOtherApps: true)
                        overlayManager.focusActiveAnnotationPanel()
                    } else {
                        restorePreviousAppFocus()
                    }
                }
            } else if restoreFocusWhenDone {
                restorePreviousAppFocus()
            }
        }
    }

    private func handleRegionCaptureAction(
        _ action: RegionCaptureAction,
        wasAnnotating: Bool,
        wasToolbarVisible: Bool,
        wasShortcutsVisible: Bool,
        snapshotWhiteboard: Bool
    ) {
        switch action {
        case .copy(let screen, let rect, let snapshot, let items):
            let currentSettings = settings
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let info = try await ScreenshotService.shared.composeFromSnapshot(
                        snapshotImage: snapshot,
                        screenSize: screen.frame.size,
                        scale: screen.backingScaleFactor,
                        cropRectInView: rect,
                        items: items,
                        settings: currentSettings,
                        copyToClipboard: true,
                        saveToDisk: currentSettings.autoSaveSessionScreenshots
                    )
                    self.finishAnnotationAfterCaptureIfNeeded(
                        wasAnnotating: wasAnnotating,
                        wasToolbarVisible: wasToolbarVisible,
                        wasShortcutsVisible: wasShortcutsVisible,
                        snapshotWhiteboard: snapshotWhiteboard,
                        screen: screen,
                        restoreFocusWhenDone: true
                    )
                    let key = info.savedURL != nil ? "banner.region_copied_and_saved" : "banner.region_copied"
                    self.showBanner(L10n.format(key, info.pixelWidth, info.pixelHeight))
                } catch {
                    self.restoreOverlaysAfterRegionCapture(
                        wasAnnotating: wasAnnotating,
                        wasToolbarVisible: wasToolbarVisible,
                        wasShortcutsVisible: wasShortcutsVisible,
                        screen: screen
                    )
                    self.showBanner(L10n.format("banner.region_capture_failed", error.localizedDescription))
                }
            }

        case .pin(let screen, let rect, let snapshot, let items):
            let currentSettings = settings
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let info = try await ScreenshotService.shared.composeFromSnapshot(
                        snapshotImage: snapshot,
                        screenSize: screen.frame.size,
                        scale: screen.backingScaleFactor,
                        cropRectInView: rect,
                        items: items,
                        settings: currentSettings,
                        copyToClipboard: true,
                        saveToDisk: currentSettings.autoSaveSessionScreenshots
                    )
                    self.finishAnnotationAfterCaptureIfNeeded(
                        wasAnnotating: wasAnnotating,
                        wasToolbarVisible: wasToolbarVisible,
                        wasShortcutsVisible: wasShortcutsVisible,
                        snapshotWhiteboard: snapshotWhiteboard,
                        screen: screen,
                        restoreFocusWhenDone: true
                    )
                    let pinScreenRect = NSRect(
                        x: screen.frame.origin.x + rect.minX,
                        y: screen.frame.origin.y + rect.minY,
                        width: rect.width,
                        height: rect.height
                    )
                    self.pinnedScreenshotManager.pin(
                        cgImage: info.cgImage,
                        pngData: info.pngData,
                        atScreenRect: pinScreenRect
                    ) { [weak self] msg in
                        self?.showBanner(msg)
                    }
                    let key = info.savedURL != nil ? "banner.region_pinned_and_saved" : "banner.region_pinned"
                    self.showBanner(L10n.format(key, info.pixelWidth, info.pixelHeight))
                } catch {
                    self.restoreOverlaysAfterRegionCapture(
                        wasAnnotating: wasAnnotating,
                        wasToolbarVisible: wasToolbarVisible,
                        wasShortcutsVisible: wasShortcutsVisible,
                        screen: screen
                    )
                    self.showBanner(L10n.format("banner.region_pin_failed", error.localizedDescription))
                }
            }

        case .save(let screen, let rect, let snapshot, let items):
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            panel.nameFieldStringValue = "ScreenMark_\(formatter.string(from: Date())).png"
            let dirPath = (settings.screenshotDirectoryPath as NSString).expandingTildeInPath
            panel.directoryURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let url = panel.url {
                let currentSettings = settings
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        let info = try await ScreenshotService.shared.composeFromSnapshot(
                            snapshotImage: snapshot,
                            screenSize: screen.frame.size,
                            scale: screen.backingScaleFactor,
                            cropRectInView: rect,
                            items: items,
                            settings: currentSettings,
                            copyToClipboard: true,
                            saveToDisk: false,
                            explicitSaveURL: url
                        )
                        self.finishAnnotationAfterCaptureIfNeeded(
                            wasAnnotating: wasAnnotating,
                            wasToolbarVisible: wasToolbarVisible,
                            wasShortcutsVisible: wasShortcutsVisible,
                            snapshotWhiteboard: snapshotWhiteboard,
                            screen: screen,
                            restoreFocusWhenDone: true
                        )
                        self.showBanner(L10n.format("banner.png_saved_and_copied", info.pixelWidth, info.pixelHeight))
                    } catch {
                        self.restoreOverlaysAfterRegionCapture(
                            wasAnnotating: wasAnnotating,
                            wasToolbarVisible: wasToolbarVisible,
                            wasShortcutsVisible: wasShortcutsVisible,
                            screen: screen
                        )
                        self.showBanner(L10n.format("banner.png_save_failed", error.localizedDescription))
                    }
                }
            } else {
                restoreOverlaysAfterRegionCapture(
                    wasAnnotating: wasAnnotating,
                    wasToolbarVisible: wasToolbarVisible,
                    wasShortcutsVisible: wasShortcutsVisible,
                    screen: screen
                )
            }

        case .ocr(let screen, let rect, let snapshot):
            finishAnnotationAfterCaptureIfNeeded(
                wasAnnotating: wasAnnotating,
                wasToolbarVisible: wasToolbarVisible,
                wasShortcutsVisible: wasShortcutsVisible,
                snapshotWhiteboard: snapshotWhiteboard,
                screen: screen,
                restoreFocusWhenDone: false
            )
            let pixelRect = GeometryEngine.pixelCropRect(
                forAppKitRect: rect,
                inScreenSize: screen.frame.size,
                scale: Double(screen.backingScaleFactor)
            )
            guard pixelRect.width >= 2, pixelRect.height >= 2,
                  let cropped = snapshot.cropping(to: pixelRect) else {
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
                    let result = try await OCRService.recognizeText(in: cropped)
                    self.ocrResultController.show(result: result, nearScreenRect: anchorScreenRect, on: screen)
                    self.showBanner(L10n.format("banner.ocr_completed", result.characterCount))
                } catch {
                    self.showBanner(error.localizedDescription)
                }
            }
        }
    }

    public func closeAllPinnedScreenshots() {
        pinnedScreenshotManager.closeAll()
        showBanner(L10n.format("banner.closed_all_pins", settings.shortcut(for: .restoreClosedPin).displayString))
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

    public func openPreferences() {
        if preferencesWindow == nil {
            let hosting = NSHostingController(rootView: PreferencesView(controller: self))
            let window = NSWindow(contentViewController: hosting)
            window.title = L10n.string("preferences.window.title")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 700, height: 675))
            window.center()
            window.isReleasedWhenClosed = false
            preferencesWindow = window
            let center = NotificationCenter.default
            let names: [Notification.Name] = [
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.willCloseNotification
            ]
            for name in names {
                let token = center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        self?.syncDynamicEscapeHotKey()
                    }
                }
                preferencesWindowObservers.append(token)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        preferencesWindow?.makeKeyAndOrderFront(nil)
        syncDynamicEscapeHotKey()
    }

    public func resetShortcutsToDefaults() {
        settings.shortcuts = AppSettings.defaultShortcuts
        showBanner(L10n.string("banner.shortcuts_reset"))
    }

    public func showBanner(_ message: String) {
        statusBannerMessage = message
        let toolbarVisible = (state.isAnnotating || state.isWhiteboardActive) && state.showFloatingToolbar
        if !toolbarVisible {
            showStandaloneToast(message)
        } else {
            toastPanel?.orderOut(nil)
        }
        bannerClearTask?.cancel()
        bannerClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            self?.statusBannerMessage = nil
            self?.toastPanel?.orderOut(nil)
        }
    }

    private func showStandaloneToast(_ message: String) {
        let screen = overlayManager.screenContaining(globalPoint: Point2D(NSEvent.mouseLocation)) ?? NSScreen.main
        let view = HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color(nsColor: .systemCyan))
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(white: 0.08, opacity: 0.90), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .fixedSize()

        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let width = max(240, ceil(size.width) + 8)
        let height = max(38, ceil(size.height) + 4)

        let panel = toastPanel ?? {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 4)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.ignoresMouseEvents = true
            p.hasShadow = true
            p.isReleasedWhenClosed = false
            toastPanel = p
            return p
        }()

        panel.contentView = hosting
        if let screen {
            let x = screen.visibleFrame.midX - width / 2.0
            let y = screen.visibleFrame.maxY - height - 24.0
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }
        panel.orderFrontRegardless()
    }

    // MARK: - AnnotationCanvasDelegate

    public func commitAnnotation(_ item: AnnotationItem) {
        state.activeDocument.append(item)
        syncAutoEraseTimer()
        overlayManager.refreshAnnotationCanvases()
    }

    public func updateAnnotation(id: UUID, newItem: AnnotationItem) {
        if state.activeDocument.updateItem(id: id, newItem: newItem) {
            syncAutoEraseTimer()
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func moveAnnotation(id: UUID, dx: Double, dy: Double) {
        if state.activeDocument.moveItem(id: id, dx: dx, dy: dy) {
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func removeAnnotation(id: UUID) {
        if state.activeDocument.removeItem(id: id) {
            syncAutoEraseTimer()
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func eraseAnnotation(at point: Point2D, displayID: UInt32) {
        if state.activeDocument.eraseItem(at: point, displayID: displayID) {
            syncAutoEraseTimer()
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func deleteAnnotations(intersecting rect: Rect2D, displayID: UInt32) {
        if state.activeDocument.deleteItems(intersecting: rect, displayID: displayID) > 0 {
            syncAutoEraseTimer()
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func nextStrokeStyle() -> StrokeColorStyle {
        state.nextStrokeStyle(settings: settings)
    }

    public func selectTool(_ tool: DrawingTool) {
        state.activeTool = tool
        // Clicking any tool while in Pass-Through automatically resumes active drawing seamlessly
        if state.isInteractivePassThrough {
            capturePreviousAppFocus()
            NSApp.activate(ignoringOtherApps: true)
            state.isInteractivePassThrough = false
            overlayManager.focusActiveAnnotationPanel()
        }
        if tool == .mosaic && !state.isWhiteboardActive {
            refreshLiveMosaicSnapshots()
        }
    }

    private func refreshLiveMosaicSnapshots() {
        let excludedNums = excludedControlWindowNumbers()
        let screens = NSScreen.screens
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let snapshots = try? await ScreenshotService.shared.captureDisplaySnapshots(
                for: screens,
                excludedWindowNumbers: excludedNums
            ), !snapshots.isEmpty {
                self.overlayManager.setLiveMosaicSnapshots(snapshots)
            }
        }
    }

    public func selectFavoriteColor(index: Int) {
        guard index >= 0 && index < settings.favoriteColors.count else { return }
        settings.useRandomGradient = false
        settings.selectedColorIndex = index
        overlayManager.syncActiveEditorsAndSelection(
            settings: settings,
            colorStyle: nextStrokeStyle(),
            updateSize: false,
            updateColor: true
        )
    }

    public func toggleRandomGradient() {
        settings.useRandomGradient.toggle()
        overlayManager.syncActiveEditorsAndSelection(
            settings: settings,
            colorStyle: nextStrokeStyle(),
            updateSize: false,
            updateColor: true
        )
    }

    public func toggleShortcutsCheatsheet() {
        state.isShortcutsCheatsheetVisible.toggle()
    }

    public func undoAnnotation() {
        if state.activeDocument.undo() {
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func redoAnnotation() {
        if state.activeDocument.redo() {
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func clearAnnotations() {
        overlayManager.commitAllActiveTextFields()
        state.activeDocument.clear()
        overlayManager.refreshAnnotationCanvases()
    }

    public func adjustStrokeWidth(delta: Double) {
        settings.adjustStrokeAndTextSize(stepDelta: delta)
        overlayManager.syncActiveEditorsAndSelection(
            settings: settings,
            colorStyle: .solid(settings.activeSolidColor),
            updateSize: true,
            updateColor: false
        )
    }

    public func captureFullScreen() {
        captureFullScreenToClipboard()
    }

    public func captureRegion() {
        beginRegionScreenshotToClipboard()
    }

    public func exitAnnotationMode() {
        if state.isAnnotating || state.isWhiteboardActive {
            toggleAnnotation(showControls: false)
        }
    }

    // MARK: - Synchronization

    private func updateMouseTrackingAndMonitors() {
        mouseTracker.setHighFrequencyTracking(state.anyCursorEffectActive)
        let needsClickMonitor = state.anyCursorEffectActive && (
            settings.cursorClickAnimationEnabled ||
            (state.isCursorHighlightActive && settings.cursorTriggerMode == .onClick)
        )
        mouseTracker.setClickMonitoringEnabled(needsClickMonitor)
        let needsModifierMonitor = (state.isAnnotating || state.isWhiteboardActive) && settings.passThroughModifier != .disabled
        mouseTracker.setModifierMonitoringEnabled(needsModifierMonitor)
    }

    private func syncAllOverlays() {
        updateMouseTrackingAndMonitors()
        syncAutoEraseTimer()
        syncDynamicEscapeHotKey()
        overlayManager.updateAnnotationVisibility(state: state)

        let showToolbar = (state.isAnnotating || state.isWhiteboardActive) && state.showFloatingToolbar
        floatingToolbar?.setVisible(showToolbar, on: overlayManager.screenContaining(globalPoint: mouseTracker.currentGlobalLocation))
        shortcutsPanel?.setVisible(state.isShortcutsCheatsheetVisible, on: overlayManager.screenContaining(globalPoint: mouseTracker.currentGlobalLocation))

        let now = Date().timeIntervalSinceReferenceDate
        pushCursorEffectsFrame(globalCursor: mouseTracker.currentGlobalLocation, now: now, forceRedraw: true)
    }
}
