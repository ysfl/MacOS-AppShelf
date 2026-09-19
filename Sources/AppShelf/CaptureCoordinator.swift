import AppKit
import Combine
import Foundation

import AppShelfCore

/// Drives a capture from shortcut to finished image.
///
/// Everything that can fail — permission, listing, freezing, cropping, writing — lands here,
/// so the overlay and the engine stay free of alert panels and pasteboards.
@MainActor
final class CaptureCoordinator: ObservableObject {
    static let shared = CaptureCoordinator()

    private let engine = CaptureEngine()
    private var overlay: CaptureOverlayController?
    private var cancellables: Set<AnyCancellable> = []

    /// A capture is already on screen. Re-entering would freeze the overlay's own pixels.
    private var isRunning = false

    /// The overlay is on screen, so the rest of the app must not answer Escape.
    var isCapturing: Bool { overlay != nil }

    private init() {}

    /// Registers the capture shortcuts and keeps them in step with the settings panel.
    func install() {
        CaptureSettings.shared.registerShortcuts()
        CaptureSettings.shared.$shortcuts
            .sink { _ in CaptureSettings.shared.registerShortcuts() }
            .store(in: &cancellables)
    }

    func handleHotKey(slot id: UInt32) {
        switch HotKeySlot(rawValue: id) {
        case .captureRegion: start(.region)
        case .captureWindow: start(.window)
        case .captureFullScreen: start(.fullScreen)
        case .search, .none: break
        }
    }

    func start(_ action: CaptureAction) {
        guard !isRunning else { return }
        isRunning = true
        Task { await run(target: action.captureTarget) }
    }

    private func run(target: CaptureTarget) async {
        defer { isRunning = false }
        guard await ensurePermission() else { return }

        let freeze: CaptureFreeze
        do {
            freeze = try await engine.freeze()
        } catch {
            ShelfLog.capture.error("Freeze failed: \(error.localizedDescription, privacy: .public)")
            fail(CaptureError.contentUnavailable)
            return
        }

        let session = CaptureSession(freeze: freeze, target: target)
        switch target {
        case .display: session.selectWholeDisplay(under: freeze.cursor)
        case .window: session.snapWindow(at: freeze.cursor)
        case .region: break
        }

        let controller = CaptureOverlayController(session: session)
        overlay = controller
        controller.onCommit = { [weak self] rect, destination in
            self?.overlay = nil
            self?.finish(rect: rect, destination: destination, freeze: freeze)
        }
        controller.onCancel = { [weak self] in self?.overlay = nil }
        controller.present()
    }

    /// Crops the frozen pixels and hands them to the requested destination.
    private func finish(rect: CGRect, destination: CaptureDestination, freeze: CaptureFreeze) {
        let preferences = CaptureSettings.shared.preferences
        guard let source = freeze.cropSource(for: rect) else {
            ShelfLog.capture.error("Selection at \(rect.origin.x, privacy: .public),\(rect.origin.y, privacy: .public) is on no frozen panel")
            fail(CaptureError.contentUnavailable)
            return
        }
        let crop = CaptureGeometry.cropRect(panelSelection: source.panelRect, in: source.panel.geometry)
        guard let image = source.panel.image.cropping(to: crop) else {
            ShelfLog.capture.error("Crop of \(Int(crop.width))x\(Int(crop.height))px returned nil")
            fail(CaptureError.croppingFailed)
            return
        }

        if preferences.playSound { CaptureOutput.playShutter() }

        switch destination {
        case .pasteboard:
            CaptureOutput.copy(image)
        case .file:
            let directory = CaptureSettings.shared.saveDirectory
            do {
                let url: URL?
                if preferences.autoSave {
                    url = try CaptureOutput.save(image, preferences: preferences, in: directory,
                                                 date: freeze.date)
                } else {
                    url = try CaptureOutput.saveWithPanel(image, preferences: preferences,
                                                          in: directory, date: freeze.date)
                }
                guard let url else { return }          // the panel was cancelled
                if preferences.copyAfterSave { CaptureOutput.copy(image) }
                ShelfLog.capture.info("Saved \(url.lastPathComponent, privacy: .public)")
            } catch {
                ShelfLog.capture.error("Save failed: \(error.localizedDescription, privacy: .public)")
                fail(CaptureError.saveFailed(error.localizedDescription))
            }
        }
    }

    // MARK: - Permission

    /// Lets the system prompt appear before anything is listed.
    ///
    /// A grant made moments ago is reported here rather than attempted, because
    /// ScreenCaptureKit keeps using the value it read at launch: capturing right after the
    /// prompt would produce a desktop-only image and the user would not know why.
    private func ensurePermission() async -> Bool {
        if CapturePermission.isGranted { return true }
        if CapturePermission.request() {
            CapturePermission.suggestRestart()
            return false
        }
        showPermissionAlert()
        return false
    }

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.shared.t("capture_permission_title")
        alert.informativeText = L10n.shared.t("capture_permission_body")
        alert.addButton(withTitle: L10n.shared.t("capture_open_settings"))
        alert.addButton(withTitle: L10n.shared.t("稍后"))
        if alert.runModal() == .alertFirstButtonReturn { CapturePermission.openSettings() }
    }

    private func fail(_ error: CaptureError) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.shared.t("capture_failed_title")
        alert.informativeText = error.message
        if error == .permissionMissing {
            alert.addButton(withTitle: L10n.shared.t("capture_open_settings"))
        }
        alert.addButton(withTitle: L10n.shared.t("好"))
        alert.runModal()
    }
}

extension CaptureAction {
    /// The command the user invoked, and the geometry that command implies.
    var captureTarget: CaptureTarget {
        switch self {
        case .region: return .region
        case .window: return .window
        case .fullScreen: return .display
        }
    }
}
