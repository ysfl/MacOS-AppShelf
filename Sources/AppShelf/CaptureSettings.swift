import AppKit
import Combine
import Foundation

import AppShelfCore

/// Persisted capture choices, and the shortcuts that trigger them.
///
/// Split from `HotKeyStore` on purpose: that one owns a single shortcut and the search
/// panel's status-item preference, and reusing it for four more shortcuts would mean
/// rewriting every existing call site for no gain.
@MainActor
final class CaptureSettings: ObservableObject {
    static let shared = CaptureSettings()

    @Published var preferences: CapturePreferences {
        didSet { persistPreferences() }
    }

    @Published var shortcuts: CaptureShortcutSet {
        didSet { persistShortcuts() }
    }

    /// Set when Carbon refuses a registration, so Settings can say which one and why.
    @Published private(set) var registrationFailures: [CaptureAction] = []

    private let defaults = UserDefaults.standard

    private init() {
        preferences = CaptureSettings.decodePreferences(defaults: defaults)
        shortcuts = CaptureSettings.decodeShortcuts(defaults: defaults) ?? .fallback
    }

    // MARK: - Shortcuts

    /// Registers every capture shortcut and reports which ones the system refused.
    @discardableResult
    func registerShortcuts() -> [CaptureAction] {
        var failures: [CaptureAction] = []
        for action in CaptureAction.allCases {
            if !HotKeyCenter.shared.register(shortcuts.hotKey(for: action), for: HotKeySlot(action)) {
                failures.append(action)
            }
        }
        registrationFailures = failures
        return failures
    }

    func setShortcut(_ shortcut: HotKey, for action: CaptureAction) {
        shortcuts.set(shortcut, for: action)
    }

    func restoreShortcut(for action: CaptureAction) {
        shortcuts.restoreDefault(for: action)
    }

    var conflictingActions: [CaptureAction] { shortcuts.conflictingActions() }

    /// Where the finished image goes by default: the Desktop, unless the user picked a folder.
    var saveDirectory: URL {
        if let path = preferences.saveDirectory, !path.isEmpty {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    private static func decodePreferences(defaults: UserDefaults) -> CapturePreferences {
        guard let data = defaults.data(forKey: ShelfDefaults.capturePreferences) else {
            return CapturePreferences()
        }
        do {
            return try JSONDecoder().decode(CapturePreferences.self, from: data)
        } catch {
            // A half-written payload must not reset the user's choices silently, and it must
            // not be kept either: the same decode fails on every launch until it is dropped.
            ShelfLog.capture.error("Capture preferences unreadable, falling back to defaults: \(error.localizedDescription, privacy: .public)")
            defaults.removeObject(forKey: ShelfDefaults.capturePreferences)
            return CapturePreferences()
        }
    }

    private static func decodeShortcuts(defaults: UserDefaults) -> CaptureShortcutSet? {
        switch CaptureShortcutCodec.decode(defaults.data(forKey: ShelfDefaults.captureShortcuts)) {
        case .unset: return nil
        case .stored(let set): return set
        case .unreadable(let reason):
            ShelfLog.capture.error("Capture shortcuts unreadable, falling back to defaults: \(reason, privacy: .public)")
            defaults.removeObject(forKey: ShelfDefaults.captureShortcuts)
            return nil
        }
    }

    private func persistPreferences() {
        guard let data = try? JSONEncoder().encode(preferences) else {
            ShelfLog.capture.error("Capture preferences could not be encoded; the choice will not survive relaunch.")
            return
        }
        defaults.set(data, forKey: ShelfDefaults.capturePreferences)
    }

    private func persistShortcuts() {
        guard let data = CaptureShortcutCodec.encode(shortcuts) else {
            ShelfLog.capture.error("Capture shortcuts could not be encoded; the choice will not survive relaunch.")
            return
        }
        defaults.set(data, forKey: ShelfDefaults.captureShortcuts)
    }
}
