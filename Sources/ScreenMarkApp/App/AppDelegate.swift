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

    public func applicationWillTerminate(_ notification: Notification) {
        controller?.flushSettingsSave()
    }

    private func runSelfCheckUI(controller: AppController, outputDir: String) {
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        controller.statusBannerMessage = nil
        controller.state.activeTool = .arrow

        let previewTooltipState = HoverTooltipState(delaySeconds: 2.0)
        previewTooltipState.activeHoverID = "act-shot-region"
        previewTooltipState.visibleTooltip = L10n.string("selfcheck.tooltip_sample")

        snapshotSwiftUI(
            FloatingToolbarView(controller: controller, tooltipState: previewTooltipState),
            size: NSSize(width: 1040, height: 106),
            to: dirURL.appendingPathComponent("ui-floating-toolbar.png")
        )
        snapshotSwiftUI(
            ShortcutsCheatsheetView(controller: controller),
            size: NSSize(width: 820, height: 640),
            to: dirURL.appendingPathComponent("ui-shortcuts-cheatsheet.png")
        )
        snapshotSwiftUI(
            PreferencesView(controller: controller),
            size: NSSize(width: 700, height: 675),
            to: dirURL.appendingPathComponent("ui-preferences.png")
        )
        snapshotAppleStylePinnedCard(to: dirURL.appendingPathComponent("ui-pinned-card.png"))
        snapshotAppleStyleTextBox(to: dirURL.appendingPathComponent("ui-inline-text-box.png"))
    }

    private func snapshotAppleStylePinnedCard(to url: URL) {
        let size = NSSize(width: 680, height: 380)
        // Build a synthetic crisp screenshot card content image
        let cardPxW = 760, cardPxH = 440
        guard let cardCtx = CGContext(
            data: nil,
            width: cardPxW,
            height: cardPxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        cardCtx.scaleBy(x: 2, y: 2)
        var settings = AppSettings()
        settings.whiteboardTheme = .white
        settings.whiteboardPattern = .dots
        CanvasRenderer.renderWhiteboard(in: cardCtx, bounds: CGRect(x: 0, y: 0, width: 380, height: 220), settings: settings)
        let sampleItems = [
            AnnotationItem(geometry: .arrow(start: Point2D(x: 34, y: 76), end: Point2D(x: 150, y: 120)), style: .solid(.presentifyBlue), lineWidth: 5),
            AnnotationItem(geometry: .rectangle(rect: Rect2D(x: 170, y: 92, width: 170, height: 90), filled: true), style: .solid(.presentifyGreen), lineWidth: 4),
            AnnotationItem(geometry: .text(origin: Point2D(x: 34, y: 158), content: L10n.string("selfcheck.pinned_card_sample"), fontSize: 22), style: .solid(.presentifyBlack), lineWidth: 3)
        ]
        CanvasRenderer.renderAnnotations(in: cardCtx, items: sampleItems, draftItem: nil, selectionRect: nil, settings: settings, now: Date().timeIntervalSinceReferenceDate)
        guard let sampleCG = cardCtx.makeImage() else { return }

        // Split light (left) / dark (right) backdrop to verify edge gradient on BOTH macOS themes
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        let leftBG = NSView(frame: NSRect(x: 0, y: 0, width: size.width / 2, height: size.height))
        leftBG.wantsLayer = true
        leftBG.layer?.backgroundColor = NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1).cgColor
        let rightBG = NSView(frame: NSRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
        rightBG.wantsLayer = true
        rightBG.layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1).cgColor
        container.addSubview(leftBG)
        container.addSubview(rightBG)

        let shadowHost = NSView(frame: NSRect(x: 150, y: 80, width: 380, height: 220))
        shadowHost.wantsLayer = true
        shadowHost.shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.32)
            s.shadowBlurRadius = 22
            s.shadowOffset = NSSize(width: 0, height: -8)
            return s
        }()

        let pinnedView = PinnedScreenshotContentView(
            frame: shadowHost.bounds,
            cgImage: sampleCG,
            pngData: Data(),
            onStatusMessage: { _ in }
        )
        pinnedView.syncOpacitySlider(0.85)
        pinnedView.setControlsVisibleForPreview(true)
        shadowHost.addSubview(pinnedView)
        container.addSubview(shadowHost)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = container
        container.layoutSubtreeIfNeeded()
        if let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) {
            container.cacheDisplay(in: container.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url)
            }
        }
    }

    private func snapshotAppleStyleTextBox(to url: URL) {
        let size = NSSize(width: 560, height: 180)
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(srgbRed: 0.14, green: 0.18, blue: 0.25, alpha: 1).cgColor

        let font = NSFont.systemFont(ofSize: 28, weight: .semibold)
        let wrapper = NSView(frame: NSRect(x: 70, y: 62, width: 420, height: 56))
        wrapper.wantsLayer = true
        wrapper.shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.32)
            s.shadowBlurRadius = 18
            s.shadowOffset = NSSize(width: 0, height: -6)
            return s
        }()

        let blur = NSVisualEffectView(frame: wrapper.bounds)
        blur.material = .hudWindow
        blur.blendingMode = .withinWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 11
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 0.75
        blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor

        let field = NSTextField(frame: NSRect(x: 14, y: 6, width: 392, height: 42))
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.font = font
        field.textColor = NSColor(cgColor: RGBAColor.presentifyWhite.cgColor)
        field.stringValue = L10n.string("selfcheck.text_box_sample")
        blur.addSubview(field)
        wrapper.addSubview(blur)
        container.addSubview(wrapper)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = container
        container.layoutSubtreeIfNeeded()
        if let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) {
            container.cacheDisplay(in: container.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url)
            }
        }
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
