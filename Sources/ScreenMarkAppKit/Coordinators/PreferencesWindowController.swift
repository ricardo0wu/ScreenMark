import AppKit
import Foundation
import ScreenMarkCore
import SwiftUI

/// Owns the Preferences `NSWindow` lifecycle and key-window state notifications.
@MainActor
public final class PreferencesWindowController {
    private var window: NSWindow?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    public init() {}

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public var isKeyAndVisible: Bool {
        (window?.isVisible == true) && (window?.isKeyWindow == true)
    }

    public var windowNumber: Int? {
        guard let window, window.isVisible else { return nil }
        return window.windowNumber
    }

    public func refreshLocalization() {
        window?.title = L10n.string("preferences.window.title")
    }

    public func show(
        controller: AppController,
        onKeyStateChanged: @escaping @MainActor () -> Void
    ) {
        if window == nil {
            let hosting = NSHostingController(rootView: PreferencesView(controller: controller))
            let win = NSWindow(contentViewController: hosting)
            win.title = L10n.string("preferences.window.title")
            win.styleMask = [.titled, .closable, .miniaturizable]
            win.setContentSize(NSSize(width: 700, height: 675))
            win.center()
            win.isReleasedWhenClosed = false
            window = win

            let names: [Notification.Name] = [
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.willCloseNotification
            ]
            for name in names {
                let token = NotificationCenter.default.addObserver(forName: name, object: win, queue: .main) { _ in
                    Task { @MainActor in
                        onKeyStateChanged()
                    }
                }
                observers.append(token)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        onKeyStateChanged()
    }
}
