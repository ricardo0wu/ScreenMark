import Carbon
import Foundation
import os
import ScreenMarkCore

@MainActor
public final class GlobalHotKeyService {
    private final class WeakBox: @unchecked Sendable {
        weak var service: GlobalHotKeyService?
        init(_ service: GlobalHotKeyService) {
            self.service = service
        }
    }

    private struct RegistryState: @unchecked Sendable {
        var nextToken: UInt = 1
        var entries: [UInt: WeakBox] = [:]
    }

    private nonisolated static let registryLock = OSAllocatedUnfairLock<RegistryState>(initialState: RegistryState())

    private nonisolated let registryToken: UInt
    private nonisolated(unsafe) var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private nonisolated(unsafe) var dynamicEscapeHotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
    private let signature: OSType = 0x534D4B31 // 'SMK1'
    private let dynamicEscapeHotKeyID: UInt32 = 9001

    private var isSuspended: Bool = false
    private var lastRegisteredSettings: AppSettings?
    private var desiredDynamicEscapeEnabled: Bool = false

    public private(set) var failedActions: Set<GlobalHotKeyAction> = []
    public var onAction: ((GlobalHotKeyAction) -> Void)?
    public var onDynamicEscapePressed: (() -> Void)?

    public var isDynamicEscapeHotKeyRegistered: Bool {
        dynamicEscapeHotKeyRef != nil
    }

    public init() {
        let token: UInt = Self.registryLock.withLock { state in
            let current = state.nextToken
            state.nextToken &+= 1
            if state.nextToken == 0 { state.nextToken = 1 }
            return current
        }
        self.registryToken = token
        Self.registryLock.withLock { state in
            state.entries[token] = WeakBox(self)
        }
        installEventHandler()
    }

    deinit {
        let token = registryToken
        Self.registryLock.withLock { state in
            _ = state.entries.removeValue(forKey: token)
        }
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        if let escRef = dynamicEscapeHotKeyRef {
            UnregisterEventHotKey(escRef)
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    @discardableResult
    public func registerAll(from settings: AppSettings) -> Set<GlobalHotKeyAction> {
        lastRegisteredSettings = settings
        guard !isSuspended else {
            return failedActions
        }
        unregisterAll()
        var failed: Set<GlobalHotKeyAction> = []
        for action in GlobalHotKeyAction.allCases {
            let combo = settings.shortcut(for: action)
            if !register(action: action, combo: combo) {
                failed.insert(action)
            }
        }
        failedActions = failed
        return failed
    }

    public func unregisterAll() {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    /// Temporarily unregisters all Carbon hotkeys (including dynamic Esc) so shortcut recording
    /// is never hijacked by an already-bound global hotkey.
    public func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        unregisterAll()
        applyDynamicEscapeRegistration(false)
    }

    /// Restores global Carbon hotkeys and dynamic Esc state after shortcut recording ends.
    @discardableResult
    public func resume() -> Set<GlobalHotKeyAction> {
        guard isSuspended else { return failedActions }
        isSuspended = false
        if let settings = lastRegisteredSettings {
            _ = registerAll(from: settings)
        }
        applyDynamicEscapeRegistration(desiredDynamicEscapeEnabled)
        return failedActions
    }

    /// Dynamically registers or unregisters a global unmodified `Esc` hotkey.
    /// Kept independent of `registerAll(from:)` so settings updates never drop it while in pass-through mode.
    public func setDynamicEscapeHotKeyEnabled(_ enabled: Bool) {
        desiredDynamicEscapeEnabled = enabled
        if isSuspended {
            applyDynamicEscapeRegistration(false)
            return
        }
        applyDynamicEscapeRegistration(enabled)
    }

    private func applyDynamicEscapeRegistration(_ enabled: Bool) {
        if enabled {
            guard dynamicEscapeHotKeyRef == nil else { return }
            var hotKeyRef: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: signature, id: dynamicEscapeHotKeyID)
            let status = RegisterEventHotKey(
                UInt32(kVK_Escape),
                0,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )
            if status == noErr, let ref = hotKeyRef {
                dynamicEscapeHotKeyRef = ref
            }
        } else {
            guard let ref = dynamicEscapeHotKeyRef else { return }
            UnregisterEventHotKey(ref)
            dynamicEscapeHotKeyRef = nil
        }
    }

    @discardableResult
    private func register(action: GlobalHotKeyAction, combo: KeyCombo) -> Bool {
        var hotKeyRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: action.numericID)
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.modifiers.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status == noErr, let ref = hotKeyRef {
            hotKeyRefs[action.numericID] = ref
            return true
        }
        return false
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let tokenPointer = UnsafeMutableRawPointer(bitPattern: registryToken)
        let callback: EventHandlerUPP = { _, eventRef, userData -> OSStatus in
            guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return status }
            let actionID = hotKeyID.id
            let token = UInt(bitPattern: userData)
            let weakService = GlobalHotKeyService.registryLock.withLock { state in
                state.entries[token]?.service
            }
            guard let service = weakService else { return OSStatus(eventNotHandledErr) }
            Task { @MainActor [weak service] in
                service?.handleHotKey(id: actionID)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            tokenPointer,
            &eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
        guard !isSuspended else { return }
        if id == dynamicEscapeHotKeyID {
            onDynamicEscapePressed?()
            return
        }
        guard let action = GlobalHotKeyAction.allCases.first(where: { $0.numericID == id }) else {
            return
        }
        onAction?(action)
    }
}
