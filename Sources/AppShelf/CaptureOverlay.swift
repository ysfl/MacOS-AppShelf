import AppKit
import Foundation

import AppShelfCore

/// A borderless panel covering exactly one frozen display.
final class CaptureOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Puts the selection UI over a `CaptureFreeze` and reports what the user chose.
///
/// One panel per display: a snapshot cannot be stretched across displays with different
/// scales. A mouse drag stays with the view that began it even after the pointer crosses
/// onto another panel, which is what lets a selection span both without any event juggling.
@MainActor
final class CaptureOverlayController {
    let session: CaptureSession

    /// The chosen rect in `capture` space and where the user asked it to go.
    var onCommit: ((CGRect, CaptureDestination) -> Void)?
    var onCancel: (() -> Void)?

    private var panels: [CaptureOverlayPanel] = []
    private var views: [CaptureOverlayView] = []
    private var actionBar: CaptureActionBar?
    private var keyMonitor: Any?
    private var outsideMonitor: Any?
    private var isTornDown = false

    init(session: CaptureSession) {
        self.session = session
    }

    func present() {
        for panel in session.freeze.panels {
            let window = CaptureOverlayPanel(
                contentRect: panel.geometry.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            let view = CaptureOverlayView(session: session, panel: panel,
                                         dimming: CaptureSettings.shared.preferences.dimming)
            window.level = .screenSaver
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.animationBehavior = .none
            window.isMovable = false
            window.contentView = view
            window.setFrame(panel.geometry.frame, display: true)
            window.orderFront(nil)
            panels.append(window)
            views.append(view)
        }

        actionBar = CaptureActionBar(
            onCopy: { [weak self] in self?.commit(destination: .pasteboard) },
            onSave: { [weak self] in self?.commit(destination: .file) },
            onCancel: { [weak self] in self?.cancel() }
        )

        session.oninvalidate = { [weak self] in self?.refresh() }
        installMonitors()
        refresh()
        panels.first?.makeKeyAndOrderFront(nil)
        if panels.first?.isKeyWindow != true {
            NSApp.activate(ignoringOtherApps: true)
            panels.first?.makeKeyAndOrderFront(nil)
        }
    }

    func dismiss() {
        guard !isTornDown else { return }
        isTornDown = true
        session.oninvalidate = nil
        removeMonitors()
        actionBar?.removeFromSuperview()
        actionBar = nil
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        views.removeAll()
    }

    private func commit(destination: CaptureDestination) {
        guard let rect = session.pendingRect else { return }
        dismiss()
        onCommit?(rect, destination)
    }

    private func cancel() {
        dismiss()
        onCancel?()
    }

    private func refresh() {
        views.forEach { $0.needsDisplay = true }
        layoutActionBar()
    }

    /// Sits the bar below the selection, or inside its bottom edge when the panel ends first.
    private func layoutActionBar() {
        guard let actionBar else { return }
        guard let rect = session.pendingRect else {
            actionBar.isHidden = true
            return
        }
        let height = session.freeze.primaryHeight
        guard let geometry = CaptureGeometry.display(containing: rect, in: session.freeze.displays,
                                                     primaryHeight: height),
              let index = session.freeze.displays.firstIndex(where: { $0.id == geometry.id }),
              index < panels.count,
              let surface = panels[index].contentView else { return }

        let local = CaptureGeometry.panelRect(rect, in: geometry, primaryHeight: height)
        // The bar is a hand-built container: `fittingSize` knows the size the buttons need,
        // but the frame stays .zero until it is given one, and a zero-sized view shows
        // nothing however correctly it is placed.
        let size = actionBar.fittingSize
        actionBar.setFrameSize(size)
        var y = local.maxY + 6
        if y + size.height > surface.bounds.height {
            y = max(6, local.maxY - size.height - 6)
        }
        if actionBar.superview !== surface { surface.addSubview(actionBar) }
        actionBar.isHidden = false
        actionBar.setFrameOrigin(NSPoint(x: min(max(6, local.midX - size.width / 2),
                                                max(6, surface.bounds.width - size.width - 6)),
                                         y: y))
    }

    // MARK: - Events

    private func installMonitors() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.panels.contains(where: { $0.isKeyWindow }) else { return event }
            return self.handleKey(event) ? nil : event
        }
        // A click in another app means the capture was abandoned.
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in
            guard let self, !self.isTornDown else { return }
            DispatchQueue.main.async { self.cancel() }
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        keyMonitor = nil
        outsideMonitor = nil
    }

    /// True when the overlay consumed the key, so the app's other handlers leave it alone.
    private func handleKey(_ event: NSEvent) -> Bool {
        let shift = event.modifierFlags.contains(.shift)
        let command = event.modifierFlags.contains(.command)
        let step: CGFloat = shift ? 10 : 1

        switch Int(event.keyCode) {
        case 53: cancel(); return true                                            // Escape
        case 36, 76: commit(destination: .pasteboard); return true                // Return, Enter
        case 8 where command: commit(destination: .pasteboard); return true        // ⌘C
        case 1 where command: commit(destination: .file); return true              // ⌘S
        case 123: session.nudge(by: CGSize(width: -step, height: 0)); return true  // ←
        case 124: session.nudge(by: CGSize(width: step, height: 0)); return true   // →
        case 125: session.nudge(by: CGSize(width: 0, height: step)); return true   // ↓
        case 126: session.nudge(by: CGSize(width: 0, height: -step)); return true  // ↑
        case 49:                                                                  // Space
            session.selectWholeDisplay(under: session.freeze.cursor)
            return true
        default: return false
        }
    }
}
