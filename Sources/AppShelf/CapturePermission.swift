import AppKit
import CoreGraphics
import Foundation

/// Screen Recording permission: what to ask for, and how to tell whether it actually works.
///
/// Preflight alone is not enough on this macOS. The grant is keyed to the code signature,
/// and this project ships ad-hoc signed builds from `Scripts/build-app.sh`, so a rebuild can
/// leave a stale entry that `CGPreflightScreenCaptureAccess` still reports as allowed while
/// ScreenCaptureKit hands back a desktop-only image. The window-list probe is the difference:
/// the system only fills in `kCGWindowName` for a process that can really see the screen.
@MainActor
enum CapturePermission {
    /// What the system's TCC database says. Cheap, and the right thing to gate a prompt on.
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Shows the system prompt the first time, and re-reads the answer after the user has
    /// visited System Settings. A second call never shows a prompt again.
    @discardableResult
    static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Whether captured pixels will actually be there.
    ///
    /// `windowCount` alone is not a signal — the list is readable without permission. Only
    /// the window *titles* are withheld, so a non-empty title on a normal-layer window is
    /// proof the grant is live. Windows that genuinely have no title are why this returns
    /// false-when-inconclusive rather than hard-failing: `CGPreflightScreenCaptureAccess`
    /// is the authority, and this is the second opinion that catches a stale grant.
    static func isVerifiedLive() -> Bool {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return false }
        for window in list where (window[kCGWindowLayer as String] as? Int) == 0 {
            let owner = window[kCGWindowOwnerName as String] as? String ?? ""
            let name = window[kCGWindowName as String] as? String ?? ""
            if !owner.isEmpty && !name.isEmpty { return true }
        }
        return false
    }

    /// Opens the exact pane the user has to tick, because "grant Screen Recording" without a
    /// route there is a dead end for anyone who has never opened it.
    static func openSettings() {
        let targets = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
            "x-apple.systempreferences:com.apple.PreferencePane.ScreenRecording"
        ]
        for target in targets {
            guard let url = URL(string: target), NSWorkspace.shared.open(url) else { continue }
            return
        }
        ShelfLog.capture.error("Could not open the Screen Recording privacy pane")
    }

    /// Whether a restart is needed after the grant. macOS applies the change to a running
    /// process inconsistently; ScreenCaptureKit is the one that keeps using the old value.
    static func suggestRestart() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.shared.t("permission_granted_restart_title")
        alert.informativeText = L10n.shared.t("permission_granted_restart_body")
        alert.addButton(withTitle: L10n.shared.t("重新启动"))
        alert.addButton(withTitle: L10n.shared.t("稍后"))
        if alert.runModal() == .alertFirstButtonReturn {
            NSApplication.shared.terminate(nil)
        }
    }
}

/// Why a capture stopped before producing an image.
enum CaptureError: Error, Equatable {
    /// Screen Recording was never granted.
    case permissionMissing
    /// The panel or window disappeared between listing it and capturing it.
    case contentUnavailable
    /// The selection did not survive cropping.
    case croppingFailed
    /// Writing the file failed, with the reason to show the user.
    case saveFailed(String)

    var messageKey: String {
        switch self {
        case .permissionMissing: return "capture_error_permission"
        case .contentUnavailable: return "capture_error_unavailable"
        case .croppingFailed: return "capture_error_crop"
        case .saveFailed: return "capture_error_save"
        }
    }
}

extension CaptureError {
    /// The text to show. `LocalizedError` is not used because its requirement is
    /// nonisolated and the translation table lives on the main actor.
    @MainActor var message: String {
        switch self {
        case .saveFailed(let reason):
            return L10n.shared.t("capture_error_save_reason", args: ["reason": reason])
        default:
            return L10n.shared.t(messageKey)
        }
    }
}
