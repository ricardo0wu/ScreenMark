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
    }

    public func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let isActive = controller.state.isAnnotating || controller.state.anyCursorEffectActive
        let symbolName = isActive ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle"
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ScreenMark") {
            image.isTemplate = true
            button.image = image
        } else {
            button.title = "SM"
        }
        button.toolTip = isActive ? "ScreenMark（运行中）" : "ScreenMark 屏幕标注"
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
            title: "保存当前标注截图…",
            hint: "",
            state: false,
            action: #selector(saveScreenshot)
        )

        menu.addItem(.separator())

        addItem(title: "快捷键速查表", hint: "/", state: state.isShortcutsCheatsheetVisible, action: #selector(toggleShortcuts))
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
