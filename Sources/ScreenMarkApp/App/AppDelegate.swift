import AppKit
import Foundation
import ScreenMarkCore
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?
    private var menuBarController: MenuBarController?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImage
        }
        let appController = AppController()
        let menuBar = MenuBarController(controller: appController)
        self.controller = appController
        self.menuBarController = menuBar

        if let idx = CommandLine.arguments.firstIndex(of: "--self-check-ui"),
           CommandLine.arguments.indices.contains(idx + 1) {
            let outputDir = CommandLine.arguments[idx + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                self.runSelfCheckUI(controller: appController, outputDir: outputDir)
                NSApp.terminate(nil)
            }
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func runSelfCheckUI(controller: AppController, outputDir: String) {
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        controller.statusBannerMessage = nil
        controller.state.activeTool = .arrow

        let previewTooltipState = HoverTooltipState(delaySeconds: 2.0)
        previewTooltipState.activeHoverID = "act-shot-region"
        previewTooltipState.visibleTooltip = "框选区域截图并复制到剪贴板（⌃⇧X）"

        snapshotSwiftUI(
            FloatingToolbarView(controller: controller, tooltipState: previewTooltipState),
            size: NSSize(width: 1040, height: 106),
            to: dirURL.appendingPathComponent("ui-floating-toolbar.png")
        )
        snapshotSwiftUI(
            ShortcutsCheatsheetView(controller: controller),
            size: NSSize(width: 700, height: 460),
            to: dirURL.appendingPathComponent("ui-shortcuts-cheatsheet.png")
        )
        snapshotSwiftUI(
            PreferencesView(controller: controller),
            size: NSSize(width: 700, height: 560),
            to: dirURL.appendingPathComponent("ui-preferences.png")
        )
    }

    private func snapshotSwiftUI<V: View>(_ view: V, size: NSSize, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1.0)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
