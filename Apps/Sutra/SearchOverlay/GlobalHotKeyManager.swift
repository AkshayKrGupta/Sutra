import Carbon
import Foundation
import SutraConfiguration
import SutraCore

/// Registers a user-configured global shortcut using Carbon's `RegisterEventHotKey`
/// so toggling the floating overlay works across apps without requiring Accessibility access.
@MainActor
final class GlobalHotKeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var currentShortcut: SearchShortcut?
    private let onTrigger: @MainActor () -> Void
    private let logger = SutraLogger(category: .app)

    private(set) var lastRegistrationError: String?

    init(onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
    }

    isolated deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    /// Installs or updates the active global shortcut; passing `nil` clears any active registration.
    func updateShortcut(_ shortcut: SearchShortcut?) {
        unregisterCurrentHotKey()
        lastRegistrationError = nil
        currentShortcut = shortcut

        guard let shortcut else {
            return
        }

        guard shortcut.hasModifiers else {
            lastRegistrationError =
                "Global shortcut '\(shortcut.displayString)' requires at least one modifier key."
            return
        }

        let handlerStatus = installHandlerIfNeeded()
        guard handlerStatus == noErr else {
            lastRegistrationError =
                "Unable to install macOS hotkey handler (OSStatus \(handlerStatus))."
            return
        }

        // 'SUTR' four-character signature.
        let hotKeyID = EventHotKeyID(signature: OSType(0x5355_5452), id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifierFlags,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        if status == noErr, let ref {
            self.hotKeyRef = ref
            logger.info("Registered global search shortcut")
        } else {
            self.hotKeyRef = nil
            lastRegistrationError =
                "Shortcut '\(shortcut.displayString)' could not be registered (OSStatus \(status)). It may conflict with a system shortcut."
            logger.error(
                SutraError(
                    code: .unsupportedOperation,
                    userMessage: lastRegistrationError ?? "Shortcut registration failed"
                )
            )
        }
    }

    private func unregisterCurrentHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func installHandlerIfNeeded() -> OSStatus {
        guard eventHandlerRef == nil else {
            return noErr
        }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        var handlerRef: EventHandlerRef?

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData)
                    .takeUnretainedValue()
                Task { @MainActor in
                    manager.handleHotKeyPressed()
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &handlerRef
        )

        if status == noErr {
            self.eventHandlerRef = handlerRef
        }
        return status
    }

    private func handleHotKeyPressed() {
        guard currentShortcut != nil else { return }
        onTrigger()
    }
}
