import AppKit
import Combine
import Foundation
import ScreenMarkCore

@MainActor
public final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let controller: AppController
    private let menu = NSMenu()
    private var cancellables: Set<AnyCancellable> = []

    public init(controller: AppController) {
        self.controller = controller
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        menu.delegate = self
        updateStatusIcon()
        statusItem.menu = menu

        controller.$state
            .map { $0.isAnnotating || $0.anyCursorEffectActive || $0.isRegionRecordingActive }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusIcon()
            }
            .store(in: &cancellables)

        controller.$settings
            .map(\.language)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusIcon()
            }
            .store(in: &cancellables)
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        rebuildMenu()
    }

    public func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let isActive = controller.state.isAnnotating || controller.state.anyCursorEffectActive || controller.state.isRegionRecordingActive
        let icon = Self.makeTechMenuBarIcon(active: isActive)
        icon.isTemplate = !isActive
        button.image = icon
        // Avoid setting NSStatusBarButton.toolTip: on macOS, NSToolTipManager can misfire
        // for LSUIElement status bar buttons and show an orphaned tooltip pill anywhere on screen.
        button.toolTip = nil
        let accessibilityLabel = isActive ? L10n.string("menubar.tooltip.active") : L10n.string("menubar.tooltip.idle")
        button.setAccessibilityTitle(accessibilityLabel)
        icon.accessibilityDescription = accessibilityLabel
    }

    private static func makeTechMenuBarIcon(active: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let s = rect.width
            let primary: NSColor = NSColor.labelColor
            let accent: NSColor = active ? NSColor(srgbRed: 0.78, green: 0.73, blue: 0.65, alpha: 1.0) : NSColor.labelColor

            // Centered precision reticle ring
            let ringDiameter = s - 6.0
            let ringOrigin = (s - ringDiameter) / 2.0
            let ringRect = NSRect(x: ringOrigin, y: ringOrigin, width: ringDiameter, height: ringDiameter)
            let ring = NSBezierPath(ovalIn: ringRect)
            ring.lineWidth = active ? 1.55 : 1.4
            primary.withAlphaComponent(active ? 0.82 : 1.0).setStroke()
            ring.stroke()

            // Symmetric crosshair ticks
            let ticks = NSBezierPath()
            ticks.lineWidth = 1.2
            ticks.lineCapStyle = .round
            let cx = ringRect.midX
            let cy = ringRect.midY
            let r = ringRect.width / 2
            ticks.move(to: NSPoint(x: cx, y: cy + r - 1.1))
            ticks.line(to: NSPoint(x: cx, y: cy + r + 1.4))
            ticks.move(to: NSPoint(x: cx, y: cy - r + 1.1))
            ticks.line(to: NSPoint(x: cx, y: cy - r - 1.4))
            ticks.move(to: NSPoint(x: cx - r + 1.1, y: cy))
            ticks.line(to: NSPoint(x: cx - r - 1.4, y: cy))
            ticks.move(to: NSPoint(x: cx + r - 1.1, y: cy))
            ticks.line(to: NSPoint(x: cx + r + 1.4, y: cy))
            ticks.stroke()

            // Centered sweeping vector trail
            let trail = NSBezierPath()
            trail.move(to: NSPoint(x: 3.8, y: 5.4))
            trail.curve(
                to: NSPoint(x: 11.8, y: 10.4),
                controlPoint1: NSPoint(x: 6.6, y: 11.8),
                controlPoint2: NSPoint(x: 9.2, y: 6.4)
            )
            trail.lineWidth = 2.0
            trail.lineCapStyle = .round
            accent.setStroke()
            trail.stroke()

            // Crisp pointer head
            let pointer = NSBezierPath()
            pointer.move(to: NSPoint(x: 15.2, y: 13.4))
            pointer.line(to: NSPoint(x: 10.0, y: 10.6))
            pointer.line(to: NSPoint(x: 12.2, y: 10.0))
            pointer.line(to: NSPoint(x: 13.8, y: 7.8))
            pointer.close()
            primary.setFill()
            pointer.fill()
            return true
        }
        return image
    }

    public func rebuildMenu() {
        menu.removeAllItems()

        let settings = controller.settings
        let state = controller.state

        addItem(
            title: state.isAnnotating ? L10n.string("menubar.stop_annotate") : L10n.string("menubar.start_annotate"),
            hint: settings.shortcut(for: .toggleAnnotate).displayString,
            state: state.isAnnotating,
            action: #selector(toggleAnnotate)
        )
        addItem(
            title: L10n.string("menubar.clean_annotate"),
            hint: settings.shortcut(for: .toggleAnnotateWithoutControls).displayString,
            state: state.isAnnotating && !state.showFloatingToolbar,
            action: #selector(toggleAnnotateClean)
        )
        addItem(
            title: L10n.string("menubar.whiteboard"),
            hint: settings.shortcut(for: .toggleWhiteboard).displayString,
            state: state.isWhiteboardActive,
            action: #selector(toggleWhiteboard)
        )

        menu.addItem(.separator())

        addItem(
            title: L10n.string("menubar.cursor_highlight"),
            hint: settings.shortcut(for: .toggleCursorHighlight).displayString,
            state: state.isCursorHighlightActive,
            action: #selector(toggleCursorHighlight)
        )
        addItem(
            title: L10n.string("menubar.spotlight"),
            hint: settings.shortcut(for: .toggleSpotlight).displayString,
            state: state.isSpotlightActive,
            action: #selector(toggleSpotlight)
        )
        addItem(
            title: L10n.string("menubar.zoom"),
            hint: settings.shortcut(for: .toggleZoom).displayString,
            state: state.isZoomActive,
            action: #selector(toggleZoom)
        )

        menu.addItem(.separator())

        addItem(
            title: L10n.string("menubar.pass_through"),
            hint: settings.shortcut(for: .toggleInteractivePassThrough).displayString,
            state: state.effectivePassThrough,
            action: #selector(togglePassThrough)
        )
        addItem(
            title: L10n.string("menubar.auto_erase"),
            hint: "",
            state: settings.autoEraseEnabled,
            action: #selector(toggleAutoErase)
        )
        addItem(
            title: L10n.string("menubar.clear_annotations"),
            hint: "⌫",
            state: false,
            action: #selector(clearAnnotations)
        )
        addItem(
            title: L10n.string("menubar.capture_full_screen"),
            hint: settings.shortcut(for: .captureFullScreen).displayString,
            state: false,
            action: #selector(captureFullScreen)
        )
        addItem(
            title: L10n.string("menubar.capture_region"),
            hint: settings.shortcut(for: .captureRegion).displayString,
            state: false,
            action: #selector(captureRegion)
        )
        if state.isRegionRecordingActive {
            addItem(
                title: L10n.string("menubar.stop_recording"),
                hint: "",
                state: true,
                action: #selector(stopRecording)
            )
        } else {
            addItem(
                title: L10n.string("menubar.record_region"),
                hint: settings.shortcut(for: .recordRegion).displayString,
                state: state.isRegionRecordingSelectionActive,
                action: #selector(recordRegion)
            )
        }
        if controller.pinnedScreenshotCount > 0 {
            addItem(
                title: L10n.format("menubar.close_all_pins", controller.pinnedScreenshotCount),
                hint: "",
                state: false,
                action: #selector(closeAllPinnedScreenshots)
            )
        }
        if controller.closedPinnedScreenshotCount > 0 {
            addItem(
                title: L10n.string("menubar.restore_closed_pin"),
                hint: settings.shortcut(for: .restoreClosedPin).displayString,
                state: false,
                action: #selector(restoreLastClosedPin)
            )
        }
        let clotheslineManager = controller.captureCoordinator.clotheslineManager
        addItem(
            title: clotheslineManager.isPanelVisible
                ? L10n.string("clothesline.hide")
                : L10n.string("menubar.clothesline_show"),
            hint: "",
            state: false,
            action: clotheslineManager.isPanelVisible ? #selector(hideClothesline) : #selector(showClothesline)
        )
        if controller.clotheslineItemCount > 0 {
            let collapsed = controller.captureCoordinator.clotheslineManager.viewModel.isCollapsed
            addItem(
                title: L10n.format("menubar.clothesline_status", controller.clotheslineItemCount),
                hint: "",
                state: false,
                action: #selector(noopClotheslineStatus)
            )
            addItem(
                title: collapsed ? L10n.string("menubar.clothesline_expand") : L10n.string("menubar.clothesline_collapse"),
                hint: "",
                state: collapsed,
                action: #selector(toggleClotheslineCollapsed)
            )
            addItem(
                title: L10n.string("menubar.clothesline_copy_all"),
                hint: "",
                state: false,
                action: #selector(copyAllClothesline)
            )
            addItem(
                title: L10n.format("menubar.clothesline_collect", controller.clotheslineItemCount),
                hint: "",
                state: false,
                action: #selector(collectClothesline)
            )
        }
        addItem(
            title: L10n.string("menubar.clothesline_reset_position"),
            hint: "",
            state: false,
            action: #selector(resetClotheslinePosition)
        )
        addItem(
            title: L10n.string("menubar.save_screenshot"),
            hint: "",
            state: false,
            action: #selector(saveScreenshot)
        )

        menu.addItem(.separator())

        addItem(title: L10n.string("menubar.shortcuts_guide"), hint: "/", state: state.isShortcutsCheatsheetVisible, action: #selector(toggleShortcuts))

        let languageItem = NSMenuItem(title: L10n.string("menubar.language"), action: nil, keyEquivalent: "")
        let languageMenu = NSMenu()
        for lang in AppLanguage.allCases {
            let item = NSMenuItem(title: lang.displayName, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lang.rawValue
            item.state = (settings.language == lang) ? .on : .off
            languageMenu.addItem(item)
        }
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)

        let prefsItem = NSMenuItem(title: L10n.string("menubar.preferences"), action: #selector(openPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.string("menubar.quit"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func addItem(title: String, hint: String, state: Bool, action: Selector) {
        let displayTitle = hint.isEmpty ? title : "\(title)   \(hint)"
        let item = NSMenuItem(title: displayTitle, action: action, keyEquivalent: "")
        item.target = self
        item.state = state ? .on : .off
        menu.addItem(item)
    }

    @objc private func toggleAnnotate() {
        controller.toggleAnnotation(showControls: controller.settings.showFloatingToolbarByDefault)
    }

    @objc private func toggleAnnotateClean() {
        controller.toggleAnnotation(showControls: false)
    }

    @objc private func toggleWhiteboard() {
        controller.toggleWhiteboard()
    }

    @objc private func toggleCursorHighlight() {
        controller.toggleCursorHighlight()
    }

    @objc private func toggleSpotlight() {
        controller.toggleSpotlight()
    }

    @objc private func toggleZoom() {
        controller.toggleZoom()
    }

    @objc private func togglePassThrough() {
        controller.toggleInteractivePassThrough()
    }

    @objc private func toggleAutoErase() {
        controller.toggleAutoErase()
    }

    @objc private func clearAnnotations() {
        controller.clearAnnotations()
    }

    @objc private func captureFullScreen() {
        controller.captureFullScreenToClipboard()
    }

    @objc private func captureRegion() {
        controller.beginRegionScreenshotToClipboard()
    }

    @objc private func recordRegion() {
        controller.beginRegionRecording()
    }

    @objc private func stopRecording() {
        controller.stopActiveRecording()
    }

    @objc private func closeAllPinnedScreenshots() {
        controller.closeAllPinnedScreenshots()
    }

    @objc private func restoreLastClosedPin() {
        controller.restoreLastClosedPinnedScreenshot()
    }

    @objc private func noopClotheslineStatus() {}

    @objc private func showClothesline() {
        // Defer until after the status-item menu finishes tracking so activation does not
        // immediately hide an NSPanel when the accessory app is inactive again.
        DispatchQueue.main.async { [weak self] in
            self?.controller.showClothesline()
        }
    }

    @objc private func hideClothesline() {
        DispatchQueue.main.async { [weak self] in
            self?.controller.hideClothesline()
        }
    }

    @objc private func toggleClotheslineCollapsed() {
        controller.toggleClotheslineCollapsed()
    }

    @objc private func collectClothesline() {
        controller.collectAllClotheslineItems()
    }

    @objc private func copyAllClothesline() {
        controller.copyAllClotheslineItems()
    }

    @objc private func resetClotheslinePosition() {
        controller.resetClotheslinePosition()
    }

    @objc private func saveScreenshot() {
        controller.saveScreenshot()
    }

    @objc private func toggleShortcuts() {
        controller.toggleShortcutsCheatsheet()
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let lang = AppLanguage(rawValue: raw) {
            controller.settings.language = lang
        }
    }

    @objc private func openPreferences() {
        controller.openPreferences()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
