import AppKit
import Carbon.HIToolbox
import Foundation

import AppShelfCore

// Re-exported so the app target can spell `HotKey` without qualifying it.
typealias HotKey = AppShelfCore.HotKey

extension HotKey {
    /// Builds a shortcut from the plain values the recorder extracted out of its key event.
    ///
    /// Takes the pieces rather than the `NSEvent`: the event is not `Sendable`, and the
    /// recorder reaches this from a main-actor hop. Main-actor isolated because the
    /// fallback key label resolves through the translation table.
    @MainActor
    init(keyCode: UInt16, cocoaModifiers: NSEvent.ModifierFlags, characters: String) {
        let modifiers = KeyModifiers(cocoaFlags: cocoaModifiers)
        self.init(keyCode: UInt32(keyCode),
                  carbonModifiers: modifiers.carbonMask,
                  display: HotKeyDisplay.string(modifiers: modifiers,
                                                keyCode: keyCode,
                                                characters: characters,
                                                unknownKeyLabel: { L10n.shared.t("key_code", args: ["n": "\($0)"]) }))
    }
}

extension KeyModifiers {
    /// Maps the Cocoa modifier set onto the script-independent one used by the codec.
    init(cocoaFlags flags: NSEvent.ModifierFlags) {
        var result: KeyModifiers = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.shift) { result.insert(.shift) }
        self = result
    }
}

/// Which command a Carbon registration belongs to.
///
/// The raw value is the `EventHotKeyID` the system hands back when the key fires, so the
/// numbers are part of the persisted contract: never renumber an existing slot.
enum HotKeySlot: UInt32, CaseIterable {
    case search = 1
    case captureRegion = 2
    case captureWindow = 3
    case captureFullScreen = 4

    init(_ action: CaptureAction) {
        switch action {
        case .region: self = .captureRegion
        case .window: self = .captureWindow
        case .fullScreen: self = .captureFullScreen
        }
    }
}

/// Registers hotkeys with Carbon so commands can be opened from any app.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private let signature: OSType = 0x4150_5348 // 'APSH'

    private var references: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var isHandlerInstalled = false

    /// Invoked on the main thread with the slot whose shortcut fired.
    var onTrigger: ((UInt32) -> Void)?

    /// Registers `shortcut` for `slot`, replacing whatever was bound to that slot.
    /// Returns false when the system refused the combination, which usually means another
    /// app already owns it.
    @discardableResult
    func register(_ shortcut: HotKey, for slot: HotKeySlot) -> Bool {
        installHandler()
        unregister(slot)

        guard shortcut.isEnabled else { return true }

        let hotKeyID = EventHotKeyID(signature: signature, id: slot.rawValue)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &reference
        )
        if status != noErr {
            ShelfLog.hotkey.error("Carbon refused slot \(slot.rawValue, privacy: .public) keyCode \(shortcut.keyCode, privacy: .public) with modifiers \(shortcut.carbonModifiers, privacy: .public): OSStatus \(status, privacy: .public). Usually another app owns it.")
            return false
        }
        references[slot.rawValue] = reference
        return true
    }

    func unregister(_ slot: HotKeySlot) {
        guard let reference = references.removeValue(forKey: slot.rawValue) else { return }
        UnregisterEventHotKey(reference)
    }

    private func trigger(_ id: UInt32) {
        onTrigger?(id)
    }

    private func installHandler() {
        guard !isHandlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, _ -> OSStatus in
                // One handler serves every slot, so the event carries which one fired.
                // Carbon hands the `EventHotKeyID` through the direct-object parameter.
                var hotKeyID = EventHotKeyID()
                var dataSize = 0
                if let eventRef, GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    &dataSize,
                    &hotKeyID
                ) == noErr {
                    let id = hotKeyID.id
                    DispatchQueue.main.async { HotKeyCenter.shared.trigger(id) }
                }
                return noErr
            },
            1,
            &spec,
            nil,
            &handler
        )
        isHandlerInstalled = status == noErr
    }
}

/// Persists the shortcut and the menu-bar preference so both scenes read the same values.
@MainActor
final class HotKeyStore: ObservableObject {
    static let shared = HotKeyStore()

    /// The shortcut in force. `.disabled` is a real, persisted choice, not a missing value.
    @Published var shortcut: HotKey {
        didSet { persistShortcut() }
    }

    @Published var showsStatusItem: Bool {
        didSet { UserDefaults.standard.set(showsStatusItem, forKey: ShelfDefaults.statusItem) }
    }

    /// Set when Carbon refuses a registration, so the settings UI can explain it.
    @Published var registrationFailed = false

    private init() {
        // `.disabled` used to fall into the same branch as "nothing stored", which quietly
        // handed ⌥Space back on every launch and made 停用 last only for one session.
        switch HotKeyCodec.decode(UserDefaults.standard.data(forKey: ShelfDefaults.hotKey)) {
        case .enabled(let saved): shortcut = saved
        case .disabled: shortcut = .disabled
        case .unset: shortcut = .fallback
        }
        showsStatusItem = UserDefaults.standard.object(forKey: ShelfDefaults.statusItem) as? Bool ?? true
    }

    func restoreDefault() { shortcut = .fallback }

    func clear() { shortcut = .disabled }

    private func persistShortcut() {
        guard let data = HotKeyCodec.encode(shortcut) else {
            ShelfLog.hotkey.error("Shortcut could not be encoded; the choice will not survive relaunch.")
            return
        }
        UserDefaults.standard.set(data, forKey: ShelfDefaults.hotKey)
    }
}
