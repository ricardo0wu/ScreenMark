import AppKit
import Foundation
import ScreenMarkCore

@MainActor
public final class MouseTrackerService {
    public private(set) var currentGlobalLocation: Point2D = Point2D(NSEvent.mouseLocation)
    public private(set) var lastMoveTimestamp: TimeInterval = Date().timeIntervalSinceReferenceDate
    public private(set) var activeRipples: [ClickRipple] = []

    public var onMouseTick: ((Point2D, TimeInterval) -> Void)?
    public var onClick: ((Point2D) -> Void)?
    public var onModifierFlagsChanged: ((NSEvent.ModifierFlags) -> Void)?
    public var onKeystroke: ((String) -> Void)?

    private nonisolated(unsafe) var timer: Timer?
    private nonisolated(unsafe) var globalClickMonitor: Any?
    private nonisolated(unsafe) var localClickMonitor: Any?
    private nonisolated(unsafe) var globalFlagsMonitor: Any?
    private nonisolated(unsafe) var localFlagsMonitor: Any?
    private nonisolated(unsafe) var localKeystrokeMonitor: Any?
    private var isTrackingHighFrequency = false
    private var isClickMonitoringEnabled = false
    private var isModifierMonitoringEnabled = false
    private var isKeystrokeMonitoringEnabled = false

    public init() {}

    deinit {
        timer?.invalidate()
        if let m = globalClickMonitor { NSEvent.removeMonitor(m) }
        if let m = localClickMonitor { NSEvent.removeMonitor(m) }
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = localKeystrokeMonitor { NSEvent.removeMonitor(m) }
    }

    public func setKeystrokeMonitoringEnabled(_ enabled: Bool) {
        guard enabled != isKeystrokeMonitoringEnabled else { return }
        isKeystrokeMonitoringEnabled = enabled
        if enabled {
            localKeystrokeMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self else { return event }
                if event.isARepeat { return event }
                let label = Self.displayLabel(for: event)
                Task { @MainActor in
                    self.onKeystroke?(label)
                }
                return event
            }
        } else if let m = localKeystrokeMonitor {
            NSEvent.removeMonitor(m)
            localKeystrokeMonitor = nil
        }
    }

    private static func displayLabel(for event: NSEvent) -> String {
        var prefix = ""
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if flags.contains(.control) { prefix += "⌃" }
        if flags.contains(.option) { prefix += "⌥" }
        if flags.contains(.shift) { prefix += "⇧" }
        if flags.contains(.command) { prefix += "⌘" }
        let key = event.charactersIgnoringModifiers?.uppercased() ?? KeyCombo.keyName(for: UInt32(event.keyCode))
        return prefix + key
    }

    public func setHighFrequencyTracking(_ enabled: Bool) {
        guard enabled != isTrackingHighFrequency else { return }
        isTrackingHighFrequency = enabled
        timer?.invalidate()
        timer = nil

        if enabled {
            let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.pollMouse()
                }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
            pollMouse()
        }
    }

    public func setClickMonitoringEnabled(_ enabled: Bool) {
        guard enabled != isClickMonitoringEnabled else { return }
        isClickMonitoringEnabled = enabled

        if enabled {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in
                    self?.recordClick()
                }
            }
            localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                Task { @MainActor in
                    self?.recordClick()
                }
                return event
            }
        } else {
            if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
            if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
            activeRipples.removeAll()
        }
    }

    public func setModifierMonitoringEnabled(_ enabled: Bool) {
        guard enabled != isModifierMonitoringEnabled else { return }
        isModifierMonitoringEnabled = enabled

        if enabled {
            globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
                let flags = event.modifierFlags
                Task { @MainActor in
                    self?.onModifierFlagsChanged?(flags)
                }
            }
            localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
                let flags = event.modifierFlags
                Task { @MainActor in
                    self?.onModifierFlagsChanged?(flags)
                }
                return event
            }
        } else {
            if let m = globalFlagsMonitor { NSEvent.removeMonitor(m); globalFlagsMonitor = nil }
            if let m = localFlagsMonitor { NSEvent.removeMonitor(m); localFlagsMonitor = nil }
        }
    }

    public func cursorHighlightAlpha(
        settings: AppSettings,
        now: TimeInterval
    ) -> Double {
        switch settings.cursorTriggerMode {
        case .always:
            return 1.0
        case .whileMoving:
            let idle = now - lastMoveTimestamp
            let delay = max(0.3, settings.cursorIdleFadeDelay)
            if idle <= delay {
                return 1.0
            }
            let fadeDuration = 0.45
            let remaining = max(0.0, 1.0 - (idle - delay) / fadeDuration)
            return remaining
        case .onClick:
            guard let newest = activeRipples.last else { return 0.0 }
            let p = newest.progress(at: now)
            return p < 1.0 ? (1.0 - p) : 0.0
        }
    }

    private func pollMouse() {
        let now = Date().timeIntervalSinceReferenceDate
        let loc = Point2D(NSEvent.mouseLocation)
        if loc.distance(to: currentGlobalLocation) > 0.4 {
            currentGlobalLocation = loc
            lastMoveTimestamp = now
        }
        activeRipples.removeAll { $0.isExpired(at: now) }
        onMouseTick?(currentGlobalLocation, now)
    }

    private func recordClick() {
        let now = Date().timeIntervalSinceReferenceDate
        let loc = Point2D(NSEvent.mouseLocation)
        currentGlobalLocation = loc
        lastMoveTimestamp = now
        activeRipples.append(ClickRipple(screenLocation: loc, createdAt: now))
        if activeRipples.count > 12 {
            activeRipples.removeFirst(activeRipples.count - 12)
        }
        onClick?(loc)
    }
}
