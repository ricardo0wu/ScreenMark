import AppKit
import Foundation
import ScreenMarkCore
import SwiftUI

/// Manages ScreenMark's standalone top-center capsule toast overlay panel.
@MainActor
public final class ToastPresenter {
    private var panel: NSPanel?
    private nonisolated(unsafe) var clearTask: Task<Void, Never>?

    public var windowNumber: Int? {
        guard let panel, panel.isVisible else { return nil }
        return panel.windowNumber
    }

    public init() {}

    deinit {
        clearTask?.cancel()
    }

    public func show(
        message: String,
        inlineToolbarVisible: Bool,
        screen: NSScreen?,
        onBannerChanged: @escaping @MainActor (String?) -> Void
    ) {
        onBannerChanged(message)
        if !inlineToolbarVisible {
            presentStandalonePanel(message: message, on: screen)
        } else {
            panel?.orderOut(nil)
        }

        clearTask?.cancel()
        clearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            onBannerChanged(nil)
            self?.panel?.orderOut(nil)
        }
    }

    public func hide() {
        clearTask?.cancel()
        clearTask = nil
        panel?.orderOut(nil)
    }

    private func presentStandalonePanel(message: String, on screen: NSScreen?) {
        let targetScreen = screen ?? NSScreen.main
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

        let toastPanel = panel ?? {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = OverlayWindowLevel.toast.windowLevel
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.ignoresMouseEvents = true
            p.hasShadow = true
            p.isReleasedWhenClosed = false
            self.panel = p
            return p
        }()

        toastPanel.contentView = hosting
        if let targetScreen {
            let x = targetScreen.visibleFrame.midX - width / 2.0
            let y = targetScreen.visibleFrame.maxY - height - 24.0
            toastPanel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }
        toastPanel.orderFrontRegardless()
    }
}
