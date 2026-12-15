import AppKit
import Combine
import Foundation
import ScreenMarkCore
import SwiftUI

@MainActor
public final class AppController: ObservableObject, AnnotationCanvasDelegate {
    @Published public var settings: AppSettings {
        didSet {
            settings.save()
            hotKeyService.registerAll(from: settings)
            PermissionsService.shared.setLaunchAtLogin(settings.launchAtLogin)
            syncAllOverlays()
        }
    }

    @Published public var state: PresentationCoordinatorState = PresentationCoordinatorState() {
        didSet {
            syncAllOverlays()
            onStateUpdated?()
        }
    }

    @Published public var statusBannerMessage: String?

    public var onStateUpdated: (() -> Void)?

    private let hotKeyService = GlobalHotKeyService()
    private let mouseTracker = MouseTrackerService()
    private let magnifierCapture = MagnifierCaptureService()
    private var overlayManager: OverlayWindowManager!
    private var floatingToolbar: FloatingToolbarPanel?
    private var shortcutsPanel: ShortcutsOverlayPanel?
    private var preferencesWindow: NSWindow?
    private var previousFrontmostApp: NSRunningApplication?
    private nonisolated(unsafe) var animationTimer: Timer?
    private nonisolated(unsafe) var bannerClearTask: Task<Void, Never>?

    public var currentSettings: AppSettings { settings }
    public var currentState: PresentationCoordinatorState { state }

    public init() {
        self.settings = AppSettings.load()
        self.overlayManager = OverlayWindowManager(canvasDelegate: self)
        self.overlayManager.onScreensChanged = { [weak self] in
            self?.syncAllOverlays()
        }

        self.floatingToolbar = FloatingToolbarPanel(controller: self)
        self.shortcutsPanel = ShortcutsOverlayPanel(controller: self)

        bindServices()
        hotKeyService.registerAll(from: settings)
    }

    deinit {
        animationTimer?.invalidate()
        bannerClearTask?.cancel()
    }

    private func bindServices() {
        hotKeyService.onAction = { [weak self] action in
            self?.handleGlobalAction(action)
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

    private func pushCursorEffectsFrame(globalCursor: Point2D, now: TimeInterval) {
        let alpha = mouseTracker.cursorHighlightAlpha(settings: settings, now: now)
        overlayManager.updateCursorEffects(
            state: state,
            settings: settings,
            globalCursor: globalCursor,
            highlightAlpha: alpha,
            ripples: mouseTracker.activeRipples,
            magnifierImage: magnifierCapture.latestImage,
            now: now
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
            restorePreviousAppFocus()
        } else {
            capturePreviousAppFocus()
            state.toggleAnnotation(showControls: showControls, settings: settings)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func toggleCursorHighlight() {
        state.isCursorHighlightActive.toggle()
        updateMouseTrackingFrequency()
    }

    public func toggleSpotlight() {
        state.isSpotlightActive.toggle()
        updateMouseTrackingFrequency()
    }

    public func toggleZoom() {
        let turningOn = !state.isZoomActive
        if turningOn && !PermissionsService.shared.hasScreenRecordingPermission {
            PermissionsService.shared.requestScreenRecordingPermission()
            showBanner("放大镜需要「录屏与系统录音」权限，可在「设置 → 通用」中开启")
        }
        state.isZoomActive = turningOn
        if !turningOn {
            magnifierCapture.reset()
        }
        updateMouseTrackingFrequency()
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

    public func toggleInteractivePassThrough() {
        guard state.isAnnotating || state.isWhiteboardActive else { return }
        state.isInteractivePassThrough.toggle()
        if state.effectivePassThrough {
            restorePreviousAppFocus()
        } else {
            capturePreviousAppFocus()
            NSApp.activate(ignoringOtherApps: true)
        }
        showBanner(state.isInteractivePassThrough ? "已开启交互穿透（鼠标点击将穿透到底层应用）" : "已恢复屏幕标注绘制")
    }

    private func capturePreviousAppFocus() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }
    }

    private func restorePreviousAppFocus() {
        previousFrontmostApp?.activate(options: [])
    }

    public func adjustEffectSize(delta: Double) {
        var updated = settings
        state.adjustEffectSize(delta: delta, settings: &updated)
        settings = updated
    }

    public func toggleAutoErase() {
        settings.autoEraseEnabled.toggle()
        showBanner(settings.autoEraseEnabled ? "自动擦除已开启（\(String(format: "%.1f 秒", settings.autoEraseDelaySeconds))）" : "自动擦除已关闭")
    }

    public func saveScreenshot(silent: Bool = false) {
        overlayManager.commitAllActiveTextFields()
        guard let screen = overlayManager.screenContaining(globalPoint: mouseTracker.currentGlobalLocation) else { return }
        ScreenshotService.shared.saveAnnotatedScreenshot(
            screen: screen,
            document: state.activeDocument,
            isWhiteboard: state.isWhiteboardActive,
            settings: settings
        ) { [weak self] result in
            guard let self, !silent else { return }
            switch result {
            case .success(let url):
                self.showBanner("截图已保存：\(url.lastPathComponent)")
            case .failure(let error):
                self.showBanner("截图保存失败：\(error.localizedDescription)")
            }
        }
    }

    public func openPreferences() {
        if preferencesWindow == nil {
            let hosting = NSHostingController(rootView: PreferencesView(controller: self))
            let window = NSWindow(contentViewController: hosting)
            window.title = "ScreenMark 设置"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 700, height: 560))
            window.center()
            window.isReleasedWhenClosed = false
            preferencesWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        preferencesWindow?.makeKeyAndOrderFront(nil)
    }

    public func resetShortcutsToDefaults() {
        settings.shortcuts = AppSettings.defaultShortcuts
        showBanner("已恢复默认快捷键")
    }

    public func showBanner(_ message: String) {
        statusBannerMessage = message
        bannerClearTask?.cancel()
        bannerClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            self?.statusBannerMessage = nil
        }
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
    }

    public func selectFavoriteColor(index: Int) {
        guard index >= 0 && index < settings.favoriteColors.count else { return }
        settings.useRandomGradient = false
        settings.selectedColorIndex = index
    }

    public func toggleRandomGradient() {
        settings.useRandomGradient.toggle()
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
        settings.strokeWidth = min(max(settings.strokeWidth + delta, 1.5), 28.0)
    }

    public func exitAnnotationMode() {
        if state.isAnnotating || state.isWhiteboardActive {
            toggleAnnotation(showControls: false)
        }
    }

    // MARK: - Synchronization

    private func updateMouseTrackingFrequency() {
        mouseTracker.setHighFrequencyTracking(state.anyCursorEffectActive)
    }

    private func syncAllOverlays() {
        updateMouseTrackingFrequency()
        syncAutoEraseTimer()
        overlayManager.updateAnnotationVisibility(state: state)

        let showToolbar = (state.isAnnotating || state.isWhiteboardActive) && state.showFloatingToolbar
        floatingToolbar?.setVisible(showToolbar, on: overlayManager.screenContaining(globalPoint: mouseTracker.currentGlobalLocation))
        shortcutsPanel?.setVisible(state.isShortcutsCheatsheetVisible, on: overlayManager.screenContaining(globalPoint: mouseTracker.currentGlobalLocation))

        let now = Date().timeIntervalSinceReferenceDate
        pushCursorEffectsFrame(globalCursor: mouseTracker.currentGlobalLocation, now: now)
    }
}
