import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import ServiceManagement

@MainActor
public final class PermissionsService {
    public static let shared = PermissionsService()

    private init() {}

    public var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Live probe via ScreenCaptureKit (more accurate than cached CGPreflightScreenCaptureAccess on macOS 15).
    public func probeScreenRecordingLive() async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return !content.displays.isEmpty
        } catch {
            return false
        }
    }

    public var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Uses Apple's official `tccutil` CLI asynchronously (non-blocking) to clear stale Screen Recording records
    /// left over from earlier builds, then opens System Settings so the user can cleanly re-enable ScreenMark once.
    public func resetStaleScreenRecordingEntryAndOpenSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.screenmark.app"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "ScreenCapture", bundleID]
        process.terminationHandler = { _ in
            Task { @MainActor in
                _ = PermissionsService.shared.requestScreenRecordingPermission()
                PermissionsService.shared.openScreenRecordingSettings()
            }
        }
        do {
            try process.run()
        } catch {
            _ = requestScreenRecordingPermission()
            openScreenRecordingSettings()
        }
    }

    /// Relaunches the current `.app` bundle cleanly so newly granted macOS TCC permissions take effect.
    public func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-n", bundleURL.path]
        try? proc.run()
        NSApp.terminate(nil)
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("[ScreenMark] LaunchAtLogin update failed: \(error.localizedDescription)")
        }
    }
}
