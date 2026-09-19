import AppKit
import Foundation

import AppShelfCore

/// The capture commands as menu items, shared by the Dock menu and the menu bar icon.
///
/// Lives with the capture code rather than in `AppDelegate`, which is one step from the
/// 300-line target and gains nothing by holding a fourth list of menu rows.
extension AppDelegate {
    /// One item per capture command, each labelled with its recorded shortcut.
    @MainActor func captureMenuItems() -> [NSMenuItem] {
        let l = L10n.shared
        var items: [NSMenuItem] = []
        for action in CaptureAction.allCases {
            let shortcut = CaptureSettings.shared.shortcuts.hotKey(for: action)
            let title = shortcut.isEnabled ? "\(l.t(action.menuKey)) (\(shortcut.display))" : l.t(action.menuKey)
            let item = NSMenuItem(title: title, action: #selector(startCapture(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            item.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
            items.append(item)
        }
        return items
    }

    @objc func startCapture(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = CaptureAction(rawValue: raw) else { return }
        CaptureCoordinator.shared.start(action)
    }
}

extension CaptureAction {
    /// The menu row for this command.
    var menuKey: String {
        switch self {
        case .region: return "capture_action_region"
        case .window: return "capture_action_window"
        case .fullScreen: return "capture_action_fullscreen"
        }
    }

    var symbol: String {
        switch self {
        case .region: return "rectangle.dashed"
        case .window: return "macwindow"
        case .fullScreen: return "display"
        }
    }
}
