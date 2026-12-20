import AppKit
import ScreenMarkAppKit

@MainActor
func bootstrapScreenMark() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

bootstrapScreenMark()
