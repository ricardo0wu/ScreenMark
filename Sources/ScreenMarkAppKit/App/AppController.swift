import AppKit
import Combine
import Foundation
import ScreenMarkCore

/// Thin root composition coordinator owning application state, settings persistence,
/// global hotkey dispatch, and declarative overlay visibility across focused sub-coordinators.
@MainActor
public final class AppController: ObservableObject, AnnotationCanvasDelegate {
    @Published public var settings: AppSettings {
        didSet {
            guard oldValue != settings else { return }
            applySettingsDiff(SettingsChangeSet(from: oldValue, to: settings))
        }
    }

    @Published public var state: PresentationCoordinatorState = PresentationCoordinatorState() {
        didSet {
            if state.overlayVisibility != oldValue.overlayVisibility ||
                state.isCursorHighlightActive != oldValue.isCursorHighlightActive ||
                state.isSpotlightActive != oldValue.isSpotlightActive ||
                state.isZoomActive != oldValue.isZoomActive ||
                state.isAnnotating != oldValue.isAnnotating ||
                state.isWhiteboardActive != oldValue.isWhiteboardActive {
                syncOverlayVisibility()
            } else {
                syncAutoEraseTimer()
                if state.activeTool != oldValue.activeTool {
                    overlayManager.refreshAnnotationCanvases()
                }
            }
            onStateUpdated?()
        }
    }

    @Published public var statusBannerMessage: String?
    @Published public var hotKeyConflicts: Set<GlobalHotKeyAction> = []
    @Published public var pinnedScreenshotCount: Int = 0
    @Published public var closedPinnedScreenshotCount: Int = 0
    @Published public var clotheslineItemCount: Int = 0

    public var onStateUpdated: (() -> Void)?

    public let dependencies: AppDependencies
    public private(set) var captureCoordinator: CaptureWorkflowCoordinator!
    public private(set) var recordingCoordinator: RecordingWorkflowCoordinator!
    public private(set) var effectsCoordinator: PresentationEffectsCoordinator!
    public let toastPresenter = ToastPresenter()

    private let preferencesWindowController = PreferencesWindowController()
    private let settingsPersistence: SettingsPersistenceController
    private let createPanels: Bool
    private var overlayManager: OverlayWindowManager!
    private var floatingToolbar: FloatingToolbarPanel?
    private var shortcutsPanel: ShortcutsOverlayPanel?
    private var previousFrontmostApp: NSRunningApplication?
    private var lastEscapeToggleTime: TimeInterval = 0
    private nonisolated(unsafe) var animationTimer: Timer?

    public var currentSettings: AppSettings { settings }
    public var currentState: PresentationCoordinatorState { state }

    public init(dependencies: AppDependencies = .live, createPanels: Bool = true) {
        self.dependencies = dependencies
        self.createPanels = createPanels
        self.settingsPersistence = SettingsPersistenceController(defaults: dependencies.settingsDefaults)
        let loadedSettings = AppSettings.load(from: dependencies.settingsDefaults)
        if createPanels { L10n.language = loadedSettings.language }
        self.settings = loadedSettings

        self.overlayManager = OverlayWindowManager(canvasDelegate: self, createPanels: createPanels)
        self.overlayManager.onScreensChanged = { [weak self] in self?.syncOverlayVisibility() }

        if createPanels {
            self.floatingToolbar = FloatingToolbarPanel(controller: self)
            self.shortcutsPanel = ShortcutsOverlayPanel(controller: self)
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(keyWindowDidChange(_:)), name: name, object: nil
                )
            }
        }

        self.effectsCoordinator = PresentationEffectsCoordinator(
            overlayManager: overlayManager,
            getState: { [weak self] in self?.state ?? PresentationCoordinatorState() },
            getSettings: { [weak self] in self?.settings ?? AppSettings() },
            setTemporaryPassThroughHeld: { [weak self] held in self?.state.isTemporaryPassThroughHeld = held },
            onMutateState: { [weak self] (apply: (inout PresentationCoordinatorState) -> Void) in
                guard let self else { return }
                apply(&self.state)
            }
        )

        let clotheslineManager = ClotheslineManager(
            pasteboard: dependencies.pasteboard,
            createPanel: createPanels,
            getCollapsed: { [weak self] in self?.settings.clotheslineCollapsed ?? false },
            setCollapsed: { [weak self] value in
                guard let self else { return }
                if self.settings.clotheslineCollapsed != value {
                    self.settings.clotheslineCollapsed = value
                }
            },
            showBanner: { [weak self] msg in self?.showBanner(msg) }
        )

        self.captureCoordinator = CaptureWorkflowCoordinator(
            screenCapture: dependencies.screenCapture,
            textRecognizer: dependencies.textRecognizer,
            pasteboard: dependencies.pasteboard,
            overlayManager: overlayManager,
            getState: { [weak self] in self?.state ?? PresentationCoordinatorState() },
            mutateState: { [weak self] (apply: (inout PresentationCoordinatorState) -> Void) in
                guard let self else { return }
                apply(&self.state)
            },
            getSettings: { [weak self] in self?.settings ?? AppSettings() },
            excludedWindowNumbersProvider: { [weak self] in self?.excludedControlWindowNumbers() ?? [] },
            capturePreviousAppFocus: { [weak self] in self?.capturePreviousAppFocus() },
            restorePreviousAppFocus: { [weak self] in self?.restorePreviousAppFocus() },
            showBanner: { [weak self] msg in self?.showBanner(msg) },
            clotheslineManager: clotheslineManager
        )
        self.captureCoordinator.onPinnedCountsChanged = { [weak self] active, closed in
            self?.pinnedScreenshotCount = active
            self?.closedPinnedScreenshotCount = closed
        }
        clotheslineManager.onItemCountChanged = { [weak self] count in
            self?.clotheslineItemCount = count
        }
        clotheslineManager.restoreOnLaunch()
        clotheslineItemCount = clotheslineManager.itemCount

        self.recordingCoordinator = RecordingWorkflowCoordinator(
            recordingService: dependencies.recordingService,
            permissions: dependencies.permissions,
            pasteboard: dependencies.pasteboard,
            getState: { [weak self] in self?.state ?? PresentationCoordinatorState() },
            mutateState: { [weak self] apply in
                guard let self else { return }
                apply(&self.state)
            },
            getSettings: { [weak self] in self?.settings ?? AppSettings() },
            excludedWindowNumbersProvider: { [weak self] in self?.excludedControlWindowNumbers() ?? [] },
            capturePreviousAppFocus: { [weak self] in self?.capturePreviousAppFocus() },
            restorePreviousAppFocus: { [weak self] in self?.restorePreviousAppFocus() },
            showBanner: { [weak self] msg in self?.showBanner(msg) },
            hangRecordingVideo: { [weak clotheslineManager] result in
                clotheslineManager?.hangRecordingVideo(result)
            }
        )
        self.captureCoordinator.onRegionRecordHandoff = { [weak self] screen, rect in
            self?.recordingCoordinator.beginRecordingHandoff(screen: screen, rect: rect)
        }

        dependencies.hotKeyService.onAction = { [weak self] action in self?.handleGlobalAction(action) }
        dependencies.hotKeyService.onDynamicEscapePressed = { [weak self] in self?.handleDynamicEscapePressed() }
        hotKeyConflicts = dependencies.hotKeyService.registerAll(from: settings)
        effectsCoordinator.syncTrackingAndMonitors(state: state, settings: settings)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        animationTimer?.invalidate()
    }

    // MARK: - Settings & HotKeys

    public func flushSettingsSave() {
        settingsPersistence.flush()
    }

    private func applySettingsDiff(_ diff: SettingsChangeSet) {
        settingsPersistence.scheduleSave(settings)

        if diff.languageChanged {
            L10n.language = settings.language
            preferencesWindowController.refreshLocalization()
            captureCoordinator.refreshLocalization()
            overlayManager.refreshAnnotationCanvases()
        }
        if diff.shortcutsChanged {
            hotKeyConflicts = dependencies.hotKeyService.registerAll(from: settings)
        }
        if diff.launchAtLoginChanged {
            dependencies.launchAtLogin.setLaunchAtLogin(settings.launchAtLogin)
        }
        if diff.monitorsChanged {
            if settings.passThroughModifier == .disabled && state.isTemporaryPassThroughHeld {
                state.isTemporaryPassThroughHeld = false
            }
            if createPanels { effectsCoordinator.syncTrackingAndMonitors(state: state, settings: settings) }
        }
        if diff.annotationAppearanceChanged && state.overlayVisibility.showAnnotationCanvas {
            overlayManager.refreshAnnotationCanvases()
        }
        if diff.cursorAppearanceChanged && state.anyCursorEffectActive {
            effectsCoordinator.pushFrame(state: state, settings: settings, forceRedraw: true)
        }
    }

    public func suspendGlobalHotKeys() { dependencies.hotKeyService.suspend() }
    public func resumeGlobalHotKeys() { hotKeyConflicts = dependencies.hotKeyService.resume() }

    // MARK: - Global Actions

    public func handleGlobalAction(_ action: GlobalHotKeyAction) {
        switch action {
        case .toggleAnnotate: toggleAnnotation(showControls: settings.showFloatingToolbarByDefault)
        case .toggleAnnotateWithoutControls: toggleAnnotation(showControls: false)
        case .toggleCursorHighlight: toggleCursorHighlight()
        case .toggleSpotlight: toggleSpotlight()
        case .toggleZoom: toggleZoom()
        case .toggleWhiteboard: toggleWhiteboard()
        case .toggleInteractivePassThrough: toggleInteractivePassThrough()
        case .decreaseEffectSize: adjustEffectSize(delta: -16.0)
        case .increaseEffectSize: adjustEffectSize(delta: 16.0)
        case .captureFullScreen: captureFullScreenToClipboard()
        case .captureRegion: beginRegionScreenshotToClipboard()
        case .recordRegion: beginRegionRecording()
        case .restoreClosedPin: restoreLastClosedPinnedScreenshot()
        }
    }

    public func toggleAnnotation(showControls: Bool) {
        if state.isAnnotating {
            overlayManager.commitAllActiveTextFields()
            if settings.autoSaveSessionScreenshots && !state.activeDocument.isEmpty {
                saveScreenshot(silent: true)
            }
            state.toggleAnnotation(showControls: showControls, settings: settings)
            overlayManager.clearLiveMosaicSnapshots()
            restorePreviousAppFocus()
        } else {
            capturePreviousAppFocus()
            if createPanels { NSApp.activate(ignoringOtherApps: true) }
            state.toggleAnnotation(showControls: showControls, settings: settings)
            overlayManager.focusActiveAnnotationPanel()
        }
    }

    public func toggleCursorHighlight() {
        state.isCursorHighlightActive.toggle()
        if state.isCursorHighlightActive && settings.autoEraseEnabled {
            state.isLaserPointerActive = true
        } else if !state.isCursorHighlightActive {
            state.isLaserPointerActive = false
            state.laserTrail = LaserTrailState()
        }
    }

    public func toggleLaserPointer() {
        state.isLaserPointerActive.toggle()
        if state.isLaserPointerActive {
            state.isCursorHighlightActive = true
        }
        if !state.isLaserPointerActive {
            state.laserTrail = LaserTrailState()
        }
    }

    public func whiteboardNextPage() {
        guard state.isWhiteboardActive else { return }
        if state.whiteboardNextPage() {
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func whiteboardPreviousPage() {
        guard state.isWhiteboardActive else { return }
        if state.whiteboardPreviousPage() {
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func toggleAllPinsVisibility() { captureCoordinator.toggleAllPinsVisibility() }

    public func closeTopmostPin() { captureCoordinator.closeTopmostPin() }
    public func toggleSpotlight() { state.isSpotlightActive.toggle() }

    public func toggleZoom() {
        let turningOn = !state.isZoomActive
        if turningOn && !dependencies.permissions.hasScreenRecordingPermission &&
            !dependencies.permissions.requestScreenRecordingPermission() {
            showBanner(L10n.string("banner.zoom_permission_required"))
            return
        }
        state.isZoomActive = turningOn
        if !turningOn { effectsCoordinator.resetMagnifier() }
    }

    public func toggleWhiteboard() {
        overlayManager.commitAllActiveTextFields()
        if !state.shouldCaptureMouseForAnnotation && !state.isWhiteboardActive {
            capturePreviousAppFocus()
        }
        state.toggleWhiteboard(settings: settings)
        if createPanels && state.shouldCaptureMouseForAnnotation { NSApp.activate(ignoringOtherApps: true) }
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
        let entering = !state.isInteractivePassThrough
        if !entering {
            capturePreviousAppFocus()
            if createPanels { NSApp.activate(ignoringOtherApps: true) }
        }
        state.isInteractivePassThrough = entering
        if state.effectivePassThrough {
            restorePreviousAppFocus()
        } else {
            overlayManager.focusActiveAnnotationPanel()
        }
        showBanner(L10n.string(state.isInteractivePassThrough ? "banner.pass_through_enabled" : "banner.pass_through_disabled"))
    }

    /// The drawing canvas and the global hotkey unwind the same layer per press.
    public func dismissPresentationOverlay() -> Bool {
        guard !state.isRegionCaptureActive, !state.isRegionRecordingSelectionActive else { return false }
        if state.overlayVisibility.showShortcutsCheatsheet {
            toggleShortcutsCheatsheet()
        } else if state.isZoomActive {
            toggleZoom()
        } else if state.isSpotlightActive {
            toggleSpotlight()
        } else if state.isCursorHighlightActive {
            toggleCursorHighlight()
        } else if state.isLaserPointerActive {
            toggleLaserPointer()
        } else {
            return false
        }
        return true
    }

    private func handleDynamicEscapePressed() {
        guard shouldRegisterDynamicEscape else { return }
        if dismissPresentationOverlay() { return }
        guard state.shouldInterceptGlobalEscapeForPassThrough else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastEscapeToggleTime >= 0.08 else { return }
        lastEscapeToggleTime = now
        toggleInteractivePassThrough()
    }

    public func adjustEffectSize(delta: Double) {
        let affectsAnnotationSize = !state.anyCursorEffectActive && (state.isAnnotating || state.isWhiteboardActive)
        var updated = settings
        state.adjustEffectSize(delta: delta, settings: &updated)
        settings = updated
        if affectsAnnotationSize {
            overlayManager.syncActiveEditorsAndSelection(settings: settings, colorStyle: .solid(settings.activeSolidColor), updateSize: true, updateColor: false)
        }
    }

    public func toggleAutoErase() {
        settings.autoEraseEnabled.toggle()
        showBanner(settings.autoEraseEnabled ? L10n.format("banner.auto_erase_enabled", settings.autoEraseDelaySeconds) : L10n.string("banner.auto_erase_disabled"))
    }

    // MARK: - Capture, Preferences & Toast Forwarding

    public func saveScreenshot(silent: Bool = false) { captureCoordinator.captureFullScreenToClipboard(saveToDisk: true, silent: silent) }
    public func captureFullScreenToClipboard(saveToDisk: Bool = false, silent: Bool = false) { captureCoordinator.captureFullScreenToClipboard(saveToDisk: saveToDisk, silent: silent) }
    public func beginRegionScreenshotToClipboard() { captureCoordinator.beginRegionScreenshotToClipboard() }
    public func beginRegionRecording() { recordingCoordinator.beginRegionRecordingSelection() }
    public func stopActiveRecording() { Task { await recordingCoordinator.stopAndSave() } }
    public func closeAllPinnedScreenshots() { captureCoordinator.closeAllPinnedScreenshots() }

    public func applyQuickBeautifyToPasteboard(from image: CGImage, pngData: Data) {
        captureCoordinator.exportBeautified(image: image, pngData: pngData, settings: settings)
    }
    public func restoreLastClosedPinnedScreenshot() { captureCoordinator.restoreLastClosedPinnedScreenshot() }

    public func toggleClotheslineCollapsed() { captureCoordinator.clotheslineManager.toggleCollapsed() }
    public func collectAllClotheslineItems() { captureCoordinator.clotheslineManager.collectAll() }
    public func copyAllClotheslineItems() { captureCoordinator.clotheslineManager.copyAllItems() }
    public func resetClotheslinePosition() { captureCoordinator.clotheslineManager.resetPosition() }
    public func showClothesline() { captureCoordinator.clotheslineManager.showClothesline() }
    public func hideClothesline() { captureCoordinator.clotheslineManager.hideClothesline() }

    public func openPreferences() {
        preferencesWindowController.show(controller: self) { [weak self] in
            self?.syncDynamicEscapeHotKey()
        }
    }

    public func resetShortcutsToDefaults() {
        settings.shortcuts = AppSettings.defaultShortcuts
        showBanner(L10n.string("banner.shortcuts_reset"))
    }

    public func showBanner(_ message: String) {
        let screen = overlayManager.screenContaining(globalPoint: Point2D(NSEvent.mouseLocation))
        toastPresenter.show(message: message, inlineToolbarVisible: !createPanels || state.overlayVisibility.showFloatingToolbar, screen: screen) { [weak self] text in
            self?.statusBannerMessage = text
        }
    }

    // MARK: - AnnotationCanvasDelegate

    public func commitAnnotation(_ item: AnnotationItem) {
        state.activeDocument.append(item)
        syncAutoEraseTimer()
        overlayManager.refreshAnnotationCanvases()
    }

    public func updateAnnotation(id: UUID, newItem: AnnotationItem, coalescingKey: UndoCoalescingKey? = nil) {
        if state.activeDocument.updateItem(id: id, newItem: newItem, coalescingKey: coalescingKey) {
            syncAutoEraseTimer()
            overlayManager.refreshAnnotationCanvases()
        }
    }

    public func moveAnnotation(id: UUID, dx: Double, dy: Double, coalescingKey: UndoCoalescingKey? = nil) {
        if state.activeDocument.moveItem(id: id, dx: dx, dy: dy, coalescingKey: coalescingKey) {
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

    public func nextStrokeStyle() -> StrokeColorStyle { state.nextStrokeStyle(settings: settings) }

    public func selectTool(_ tool: DrawingTool) {
        state.activeTool = tool
        if state.isInteractivePassThrough {
            capturePreviousAppFocus()
            if createPanels { NSApp.activate(ignoringOtherApps: true) }
            state.isInteractivePassThrough = false
            overlayManager.focusActiveAnnotationPanel()
        }
        if tool == .mosaic && !state.isWhiteboardActive {
            captureCoordinator.refreshLiveMosaicSnapshots()
        }
    }

    public func selectFavoriteColor(index: Int) {
        guard index >= 0 && index < settings.favoriteColors.count else { return }
        settings.useRandomGradient = false
        settings.selectedColorIndex = index
        overlayManager.syncActiveEditorsAndSelection(settings: settings, colorStyle: nextStrokeStyle(), updateSize: false, updateColor: true)
    }

    public func toggleRandomGradient() {
        settings.useRandomGradient.toggle()
        overlayManager.syncActiveEditorsAndSelection(settings: settings, colorStyle: nextStrokeStyle(), updateSize: false, updateColor: true)
    }

    public func toggleShortcutsCheatsheet() { state.isShortcutsCheatsheetVisible.toggle() }
    public func undoAnnotation() { if state.activeDocument.undo() { overlayManager.refreshAnnotationCanvases() } }
    public func redoAnnotation() { if state.activeDocument.redo() { overlayManager.refreshAnnotationCanvases() } }
    public func clearAnnotations() { overlayManager.commitAllActiveTextFields(); state.activeDocument.clear(); overlayManager.refreshAnnotationCanvases() }

    public func adjustStrokeWidth(delta: Double) {
        settings.adjustStrokeAndTextSize(stepDelta: delta)
        overlayManager.syncActiveEditorsAndSelection(settings: settings, colorStyle: .solid(settings.activeSolidColor), updateSize: true, updateColor: false)
    }

    public func captureFullScreen() { captureFullScreenToClipboard() }
    public func captureRegion() { beginRegionScreenshotToClipboard() }
    public func exitAnnotationMode() { if state.isAnnotating || state.isWhiteboardActive { toggleAnnotation(showControls: false) } }

    // MARK: - Declarative Overlay Synchronization & Auto-Erase

    private func syncOverlayVisibility() {
        let plan = state.overlayVisibility
        syncAutoEraseTimer()
        syncDynamicEscapeHotKey()
        guard createPanels else { return }
        effectsCoordinator.syncTrackingAndMonitors(state: state, settings: settings)
        overlayManager.updateAnnotationVisibility(state: state)

        let targetScreen = overlayManager.screenContaining(globalPoint: effectsCoordinator.currentGlobalLocation)
        floatingToolbar?.setVisible(plan.showFloatingToolbar, on: targetScreen)
        shortcutsPanel?.setVisible(plan.showShortcutsCheatsheet, on: targetScreen)
        effectsCoordinator.pushFrame(state: state, settings: settings, forceRedraw: true)
    }

    @objc private func keyWindowDidChange(_ notification: Notification) {
        // AppKit can still report the previous key window inside a resign notification.
        Task { @MainActor [weak self] in self?.syncDynamicEscapeHotKey() }
    }

    private var shouldRegisterDynamicEscape: Bool {
        shouldRegisterDynamicEscape(
            keyWindow: createPanels ? NSApp.keyWindow : nil,
            modalWindow: createPanels ? NSApp.modalWindow : nil
        )
    }

    func shouldRegisterDynamicEscape(keyWindow: NSWindow?, modalWindow: NSWindow?) -> Bool {
        let plan = state.overlayVisibility
        guard plan.interceptGlobalEscape, modalWindow == nil,
              !preferencesWindowController.isKeyAndVisible else { return false }
        guard let window = keyWindow else { return true }
        // Focused panels and text editors handle their own Esc. A pass-through
        // canvas can remain key briefly while focus returns to the previous app.
        return window is AnnotationOverlayPanel && !plan.captureMouseForAnnotation &&
            !(window.firstResponder is NSTextView)
    }

    private func syncDynamicEscapeHotKey() {
        dependencies.hotKeyService.setDynamicEscapeHotKeyEnabled(shouldRegisterDynamicEscape)
    }

    private func syncAutoEraseTimer() {
        let needsTimer = state.activeDocument.hasAutoErasingItems
        if needsTimer && animationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tickAutoErase() }
            }
            RunLoop.main.add(timer, forMode: .common)
            animationTimer = timer
        } else if !needsTimer, let existing = animationTimer {
            existing.invalidate()
            animationTimer = nil
        }
    }

    private func tickAutoErase() {
        guard state.activeDocument.hasAutoErasingItems else { syncAutoEraseTimer(); return }
        _ = state.activeDocument.pruneExpired(at: Date().timeIntervalSinceReferenceDate)
        overlayManager.refreshAnnotationCanvases()
        syncAutoEraseTimer()
    }

    private func excludedControlWindowNumbers() -> Set<Int> {
        var nums = overlayManager.overlayWindowNumbers
        if let n = floatingToolbar?.windowNumber { nums.insert(n) }
        if let n = shortcutsPanel?.windowNumber { nums.insert(n) }
        if let n = toastPresenter.windowNumber { nums.insert(n) }
        if let n = preferencesWindowController.windowNumber { nums.insert(n) }
        if let n = captureCoordinator.ocrWindowNumber { nums.insert(n) }
        if let n = captureCoordinator.pinAnnotationToolbarWindowNumber { nums.insert(n) }
        for n in captureCoordinator.clotheslineWindowNumbers { nums.insert(n) }
        nums.formUnion(recordingCoordinator.recordingWindowNumbers)
        return nums
    }

    private func capturePreviousAppFocus() {
        guard createPanels else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }
    }

    private func restorePreviousAppFocus() {
        guard let app = previousFrontmostApp, !app.isTerminated else { return }
        app.activate()
    }
}
