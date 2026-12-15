import AppKit
import Combine
import Foundation
import ScreenMarkCore

@MainActor
public final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let controller: AppController
    private let menu = NSMenu()
    private var cancellables: Set<AnyCancellable> = []

    public init(controller: AppController) {
        self.controller = controller
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        updateStatusIcon()
        rebuildMenu()
        statusItem.menu = menu

        controller.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusIcon()
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        controller.$settings
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        controller.$pinnedScreenshotCount
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        controller.$closedPinnedScreenshotCount
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)
    }

    public func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let isActive = controller.state.isAnnotating || controller.state.anyCursorEffectActive
        let icon = Self.makeTechMenuBarIcon(active: isActive)
        icon.isTemplate = !isActive
        button.image = icon
        button.toolTip = isActive ? "ScreenMark（运行中）" : "ScreenMark 屏幕标注"
    }

    private static func makeTechMenuBarIcon(active: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let s = rect.width
            let primary: NSColor = active ? NSColor(srgbRed: 0.05, green: 0.78, blue: 1.0, alpha: 1.0) : NSColor.labelColor
            let accent: NSColor = active ? NSColor(srgbRed: 0.72, green: 0.30, blue: 1.0, alpha: 1.0) : NSColor.labelColor

            // Sci-fi targeting ring
            let ringRect = NSRect(x: 2.2, y: 2.2, width: s - 5.4, height: s - 5.4)
            let ring = NSBezierPath(ovalIn: ringRect)
            ring.lineWidth = active ? 1.8 : 1.5
            primary.setStroke()
            ring.stroke()

            // Precision crosshair ticks
            let ticks = NSBezierPath()
            ticks.lineWidth = 1.3
            ticks.lineCapStyle = .round
            let cx = ringRect.midX
            let cy = ringRect.midY
            let r = ringRect.width / 2
            ticks.move(to: NSPoint(x: cx, y: cy + r - 1.2))
            ticks.line(to: NSPoint(x: cx, y: cy + r + 1.5))
            ticks.move(to: NSPoint(x: cx, y: cy - r + 1.2))
            ticks.line(to: NSPoint(x: cx, y: cy - r - 1.5))
            ticks.move(to: NSPoint(x: cx - r + 1.2, y: cy))
            ticks.line(to: NSPoint(x: cx - r - 1.5, y: cy))
            ticks.stroke()

            // Sweeping vector trail
            let trail = NSBezierPath()
            trail.move(to: NSPoint(x: 3.4, y: 5.2))
            trail.curve(
                to: NSPoint(x: 11.4, y: 10.6),
                controlPoint1: NSPoint(x: 6.2, y: 11.4),
                controlPoint2: NSPoint(x: 8.8, y: 6.4)
            )
            trail.lineWidth = 2.0
            trail.lineCapStyle = .round
            accent.setStroke()
            trail.stroke()

            // Precision pointer head
            let pointer = NSBezierPath()
            pointer.move(to: NSPoint(x: 16.4, y: 15.6))
            pointer.line(to: NSPoint(x: 10.2, y: 11.8))
            pointer.line(to: NSPoint(x: 12.6, y: 11.1))
            pointer.line(to: NSPoint(x: 14.4, y: 8.6))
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
            title: state.isAnnotating ? "结束屏幕标注" : "开始屏幕标注",
            hint: settings.shortcut(for: .toggleAnnotate).displayString,
            state: state.isAnnotating,
            action: #selector(toggleAnnotate)
        )
        addItem(
            title: "纯净标注（隐藏控制条）",
            hint: settings.shortcut(for: .toggleAnnotateWithoutControls).displayString,
            state: state.isAnnotating && !state.showFloatingToolbar,
            action: #selector(toggleAnnotateClean)
        )
        addItem(
            title: "白板模式",
            hint: settings.shortcut(for: .toggleWhiteboard).displayString,
            state: state.isWhiteboardActive,
            action: #selector(toggleWhiteboard)
        )

        menu.addItem(.separator())

        addItem(
            title: "鼠标高亮光环",
            hint: settings.shortcut(for: .toggleCursorHighlight).displayString,
            state: state.isCursorHighlightActive,
            action: #selector(toggleCursorHighlight)
        )
        addItem(
            title: "聚光灯模式",
            hint: settings.shortcut(for: .toggleSpotlight).displayString,
            state: state.isSpotlightActive,
            action: #selector(toggleSpotlight)
        )
        addItem(
            title: "屏幕放大镜",
            hint: settings.shortcut(for: .toggleZoom).displayString,
            state: state.isZoomActive,
            action: #selector(toggleZoom)
        )

        menu.addItem(.separator())

        addItem(
            title: "交互穿透模式",
            hint: settings.shortcut(for: .toggleInteractivePassThrough).displayString,
            state: state.effectivePassThrough,
            action: #selector(togglePassThrough)
        )
        addItem(
            title: "笔迹自动擦除",
            hint: "",
            state: settings.autoEraseEnabled,
            action: #selector(toggleAutoErase)
        )
        addItem(
            title: "清空当前标注",
            hint: "⌫",
            state: false,
            action: #selector(clearAnnotations)
        )
        addItem(
            title: "全屏截图到剪贴板",
            hint: settings.shortcut(for: .captureFullScreen).displayString,
            state: false,
            action: #selector(captureFullScreen)
        )
        addItem(
            title: "框选区域截图（原位悬浮 + 复制）",
            hint: settings.shortcut(for: .captureRegion).displayString,
            state: false,
            action: #selector(captureRegion)
        )
        if controller.pinnedScreenshotCount > 0 {
            addItem(
                title: "关闭全部悬浮截图（\(controller.pinnedScreenshotCount)）",
                hint: "",
                state: false,
                action: #selector(closeAllPinnedScreenshots)
            )
        }
        if controller.closedPinnedScreenshotCount > 0 {
            addItem(
                title: "恢复刚关闭的悬浮截图",
                hint: settings.shortcut(for: .restoreClosedPin).displayString,
                state: false,
                action: #selector(restoreLastClosedPin)
            )
        }
        addItem(
            title: "保存当前标注截图到文件…",
            hint: "",
            state: false,
            action: #selector(saveScreenshot)
        )

        menu.addItem(.separator())

        addItem(title: "使用指南与快捷键速查", hint: "/", state: state.isShortcutsCheatsheetVisible, action: #selector(toggleShortcuts))
        let prefsItem = NSMenuItem(title: "偏好设置…", action: #selector(openPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 ScreenMark", action: #selector(quitApp), keyEquivalent: "q")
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

    @objc private func closeAllPinnedScreenshots() {
        controller.closeAllPinnedScreenshots()
    }

    @objc private func restoreLastClosedPin() {
        controller.restoreLastClosedPinnedScreenshot()
    }

    @objc private func saveScreenshot() {
        controller.saveScreenshot()
    }

    @objc private func toggleShortcuts() {
        controller.toggleShortcutsCheatsheet()
    }

    @objc private func openPreferences() {
        controller.openPreferences()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
