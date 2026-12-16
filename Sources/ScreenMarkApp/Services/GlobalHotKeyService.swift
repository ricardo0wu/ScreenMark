import Carbon
import Foundation
import ScreenMarkCore

@MainActor
public final class GlobalHotKeyService {
    private nonisolated(unsafe) var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private nonisolated(unsafe) var dynamicEscapeHotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
    private let signature: OSType = 0x534D4B31 // 'SMK1'
    private let dynamicEscapeHotKeyID: UInt32 = 9001

    public private(set) var failedActions: Set<GlobalHotKeyAction> = []
    public var onAction: ((GlobalHotKeyAction) -> Void)?
    public var onDynamicEscapePressed: (() -> Void)?

    public var isDynamicEscapeHotKeyRegistered: Bool {
        dynamicEscapeHotKeyRef != nil
    }

    public init() {
        installEventHandler()
    }

    deinit {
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

    /// Dynamically registers or unregisters a global unmodified `Esc` hotkey.
    /// Kept independent of `registerAll(from:)` so settings updates never drop it while in pass-through mode.
    public func setDynamicEscapeHotKeyEnabled(_ enabled: Bool) {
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
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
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
            let service = Unmanaged<GlobalHotKeyService>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                service.handleHotKey(id: actionID)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            selfPointer,
            &eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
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
