import AppKit
import Foundation
import ScreenMarkCore

/// Coordinates cursor highlight, spotlight, click ripples, screen magnifier streaming,
/// and on-demand mouse/modifier event monitoring.
@MainActor
public final class PresentationEffectsCoordinator {
    public let mouseTracker = MouseTrackerService()
    public let magnifierCapture = MagnifierCaptureService()

    public var currentGlobalLocation: Point2D {
        mouseTracker.currentGlobalLocation
    }

    private let overlayManager: OverlayWindowManager
    private let getState: () -> PresentationCoordinatorState
    private let getSettings: () -> AppSettings
    private let setTemporaryPassThroughHeld: (Bool) -> Void
    private let onMutateState: (((inout PresentationCoordinatorState) -> Void) -> Void)?

    public init(
        overlayManager: OverlayWindowManager,
        getState: @escaping () -> PresentationCoordinatorState,
        getSettings: @escaping () -> AppSettings,
        setTemporaryPassThroughHeld: @escaping (Bool) -> Void,
        onMutateState: (((inout PresentationCoordinatorState) -> Void) -> Void)? = nil
    ) {
        self.overlayManager = overlayManager
        self.getState = getState
        self.getSettings = getSettings
        self.setTemporaryPassThroughHeld = setTemporaryPassThroughHeld
        self.onMutateState = onMutateState

        mouseTracker.onMouseTick = { [weak self] loc, now in
            self?.handleMouseTick(globalCursor: loc, now: now)
        }
        mouseTracker.onClick = { [weak self] loc in
            guard let self else { return }
            self.handleMouseTick(globalCursor: loc, now: Date().timeIntervalSinceReferenceDate)
        }
        mouseTracker.onModifierFlagsChanged = { [weak self] flags in
            self?.handleModifierFlagsChanged(flags)
        }
        mouseTracker.onKeystroke = { [weak self] label in
            self?.recordKeystroke(label)
        }
    }

    private func recordKeystroke(_ label: String) {
        let now = Date().timeIntervalSinceReferenceDate
        self.onMutateState?({ state in
            state.keystrokeVisualizer.push(label: label, at: now)
        })
    }

    public func syncTrackingAndMonitors(state: PresentationCoordinatorState, settings: AppSettings) {
        mouseTracker.setHighFrequencyTracking(state.anyCursorEffectActive)
        let needsClickMonitor = state.anyCursorEffectActive && (
            settings.cursorClickAnimationEnabled ||
            (state.isCursorHighlightActive && settings.cursorTriggerMode == .onClick)
        )
        mouseTracker.setClickMonitoringEnabled(needsClickMonitor)
        let needsModifierMonitor = (state.isAnnotating || state.isWhiteboardActive) && settings.passThroughModifier != .disabled
        mouseTracker.setModifierMonitoringEnabled(needsModifierMonitor)
        mouseTracker.setKeystrokeMonitoringEnabled(state.isAnnotating || state.isWhiteboardActive || state.anyCursorEffectActive)
    }

    public func resetMagnifier() {
        magnifierCapture.reset()
    }

    public func pushFrame(
        state: PresentationCoordinatorState,
        settings: AppSettings,
        globalCursor: Point2D? = nil,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate,
        forceRedraw: Bool = false
    ) {
        let cursor = globalCursor ?? mouseTracker.currentGlobalLocation
        let alpha = mouseTracker.cursorHighlightAlpha(settings: settings, now: now)
        overlayManager.updateCursorEffects(
            state: state,
            settings: settings,
            globalCursor: cursor,
            highlightAlpha: alpha,
            ripples: mouseTracker.activeRipples,
            magnifierImage: magnifierCapture.latestImage,
            now: now,
            forceRedraw: forceRedraw
        )
    }

    private func handleModifierFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        let state = getState()
        guard state.isAnnotating || state.isWhiteboardActive else { return }
        let settings = getSettings()
        switch settings.passThroughModifier {
        case .fnKey:
            let held = flags.contains(.function)
            if state.isTemporaryPassThroughHeld != held {
                setTemporaryPassThroughHeld(held)
            }
        case .capsLock:
            let locked = flags.contains(.capsLock)
            if state.isTemporaryPassThroughHeld != locked {
                setTemporaryPassThroughHeld(locked)
            }
        case .disabled:
            if state.isTemporaryPassThroughHeld {
                setTemporaryPassThroughHeld(false)
            }
        }
    }

    private func handleMouseTick(globalCursor: Point2D, now: TimeInterval) {
        var state = getState()
        guard state.anyCursorEffectActive else { return }
        let settings = getSettings()

        if state.isLaserPointerActive {
            self.onMutateState?({ s in
                s.laserTrail.append(location: globalCursor, at: now)
            })
            state = getState()
        }

        if state.isZoomActive, let screen = overlayManager.screenContaining(globalPoint: globalCursor) {
            magnifierCapture.requestFrame(
                atGlobalCursor: globalCursor,
                on: screen,
                lensSize: settings.zoomLensSize,
                zoomLevel: settings.zoomLevel
            ) { [weak self] in
                guard let self else { return }
                self.pushFrame(
                    state: self.getState(),
                    settings: self.getSettings(),
                    globalCursor: self.mouseTracker.currentGlobalLocation,
                    now: Date().timeIntervalSinceReferenceDate
                )
            }
        }

        pushFrame(state: state, settings: settings, globalCursor: globalCursor, now: now)
    }
}
