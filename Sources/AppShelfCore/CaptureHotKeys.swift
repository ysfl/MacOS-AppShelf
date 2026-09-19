import Foundation

/// The capture commands that can each carry their own global shortcut.
public enum CaptureAction: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case region
    case window
    case fullScreen

    /// Number-row keys next to macOS' own ⌘⇧3/⌘⇧4, with Option instead of Command:
    /// the system pairings are claimed by Screen Shot.app and cannot be taken over.
    public static let fallbackShortcuts: [CaptureAction: HotKey] = [
        .region: HotKey(keyCode: 19, carbonModifiers: CarbonModifier.option | CarbonModifier.shift, display: "⌥⇧2"),
        .window: HotKey(keyCode: 20, carbonModifiers: CarbonModifier.option | CarbonModifier.shift, display: "⌥⇧3"),
        .fullScreen: HotKey(keyCode: 18, carbonModifiers: CarbonModifier.option | CarbonModifier.shift, display: "⌥⇧1")
    ]

    public static func fallbackShortcut(for action: CaptureAction) -> HotKey {
        fallbackShortcuts[action] ?? .disabled
    }
}

/// A persisted shortcut per capture command.
///
/// `disabled` and `unset` stay separate the same way `HotKeyCodec` keeps them apart: the
/// payload stores a real `.disabled` entry, and only a missing key falls back to the
/// default. Collapsing the two is T-007 — "switched off" coming back as the default on
/// the next launch.
public struct CaptureShortcutSet: Codable, Equatable, Sendable {
    public private(set) var entries: [String: HotKey]

    public init(entries: [String: HotKey] = [:]) {
        self.entries = entries
    }

    public static let fallback = CaptureShortcutSet()

    public func hotKey(for action: CaptureAction) -> HotKey {
        entries[action.rawValue] ?? CaptureAction.fallbackShortcut(for: action)
    }

    public mutating func set(_ shortcut: HotKey, for action: CaptureAction) {
        entries[action.rawValue] = shortcut
    }

    public mutating func restoreDefault(for action: CaptureAction) {
        entries[action.rawValue] = CaptureAction.fallbackShortcut(for: action)
    }

    /// Every command's shortcut, in `allCases` order, so the settings list is stable.
    public var shortcuts: [(action: CaptureAction, shortcut: HotKey)] {
        CaptureAction.allCases.map { ($0, hotKey(for: $0)) }
    }

    /// Actions that claim a combination another action already claims.
    ///
    /// `RegisterEventHotKey` accepts both registrations and only ever fires the first, so
    /// the second shortcut looks configured while doing nothing. The settings panel has to
    /// say so instead of letting the user guess.
    public func conflictingActions() -> [CaptureAction] {
        var seen: [String: CaptureAction] = [:]
        var conflicts: [CaptureAction] = []
        for action in CaptureAction.allCases {
            let shortcut = hotKey(for: action)
            guard shortcut.isEnabled else { continue }
            let key = "\(shortcut.keyCode)-\(shortcut.carbonModifiers)"
            if let previous = seen[key], !conflicts.contains(action) {
                conflicts.append(action)
                if !conflicts.contains(previous) { conflicts.append(previous) }
            }
            seen[key] = action
        }
        return conflicts
    }
}

public enum CaptureShortcutCodec {
    public static func encode(_ set: CaptureShortcutSet) -> Data? {
        try? JSONEncoder().encode(set.entries)
    }

    public static func decode(_ data: Data?) -> CaptureShortcutDecode {
        guard let data else { return .unset }
        do {
            return .stored(CaptureShortcutSet(entries: try JSONDecoder().decode([String: HotKey].self, from: data)))
        } catch {
            return .unreadable(String(describing: error))
        }
    }
}

/// The three things stored shortcuts can turn out to be, for the same reason `StoredHotKey`
/// spells them out: "nothing saved" may take the defaults, "unreadable" may not.
public enum CaptureShortcutDecode: Equatable, Sendable {
    case unset
    case unreadable(String)
    case stored(CaptureShortcutSet)
}
