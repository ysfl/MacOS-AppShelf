import AppKit
import Foundation

import AppShelfCore

/// Draws one frozen display and the selection on top of it, and turns mouse input into
/// session state.
///
/// Flipped so the view's coordinates are the same `panel` space the geometry layer produces:
/// a converted rect is drawn without another flip, which is the step where a mirrored
/// selection would come from.
@MainActor
final class CaptureOverlayView: NSView {
    private let session: CaptureSession
    private let panel: FrozenPanel
    private let dimming: CGFloat

    /// Right-click leaves the capture, so the view asks rather than decides.
    var onRequestCancel: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    init(session: CaptureSession, panel: FrozenPanel, dimming: CGFloat) {
        self.session = session
        self.panel = panel
        self.dimming = dimming
        super.init(frame: NSRect(origin: .zero, size: panel.geometry.frame.size))
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not part of this app's windows")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Space

    private var primaryHeight: CGFloat { session.freeze.primaryHeight }

    private func local(_ capture: CGRect) -> CGRect {
        CaptureGeometry.panelRect(capture, in: panel.geometry, primaryHeight: primaryHeight)
    }

    private func capture(pointInView point: CGPoint) -> CGPoint {
        let origin = panel.geometry.captureFrame(primaryHeight: primaryHeight).origin
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    private func capturePoint(of event: NSEvent) -> CGPoint {
        capture(pointInView: convert(event.locationInWindow, from: nil))
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        drawSnapshot()

        guard let pending = session.pendingRect.map({ local($0) }),
              pending.width > 1, pending.height > 1 else {
            fillDimming(around: .null)
            drawWindowHighlight()
            return
        }
        let visible = pending.intersection(bounds)
        guard visible.width > 1, visible.height > 1 else { return }
        fillDimming(around: visible)
        drawSelection(visible)
        drawSizeLabel(for: pending)
    }

    /// Draws the snapshot through a flipped CTM.
    ///
    /// This view is flipped so its coordinates are the geometry layer's panel space, but
    /// `NSImage.draw(in:)` follows the destination context and lands the bitmap upside down
    /// there — the screen came back mirrored. The pixels themselves are top-left origin,
    /// which is also what the crop uses, so only the drawing needs the correction.
    private func drawSnapshot() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(panel.image, in: CGRect(origin: .zero, size: bounds.size))
        context.restoreGState()
    }

    /// Dims everything except `hole`, which is `.null` when nothing is selected yet.
    private func fillDimming(around hole: CGRect) {
        let path = NSBezierPath()
        path.appendRect(bounds)
        if !hole.isNull, hole.width > 1, hole.height > 1 { path.appendRect(hole) }
        path.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(min(max(CGFloat(dimming), 0), 0.85)).setFill()
        path.fill()
    }

    private func drawWindowHighlight() {
        guard CaptureSettings.shared.preferences.highlightWindows,
              let window = session.snappedWindow else { return }
        let rect = local(window.frame).intersection(bounds)
        guard rect.width > 1, rect.height > 1 else { return }

        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 2
        border.stroke()

        var badge = window.label.isEmpty ? L10n.shared.t("窗口") : window.label
        if badge.count > 24 { badge = String(badge.prefix(24)) + "…" }
        drawBadge(badge, above: rect)
    }

    private func drawSelection(_ rect: CGRect) {
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1.5
        border.stroke()

        guard session.selection != nil else { return }
        NSColor.white.setFill()
        NSColor.controlAccentColor.setStroke()
        for handle in handleRects(for: rect) {
            let dot = NSBezierPath(rect: handle)
            dot.lineWidth = 1
            dot.fill()
            dot.stroke()
        }
    }

    /// Handle positions in view coordinates, shared with the hit test so the drawn grip is
    /// the grabbed grip.
    private func handleRects(for rect: CGRect) -> [CGRect] {
        let side: CGFloat = 8
        let x = [rect.minX, rect.midX, rect.maxX]
        let y = [rect.minY, rect.midY, rect.maxY]
        var result: [CGRect] = []
        for cy in y {
            for cx in x where !(cx == rect.midX && cy == rect.midY) {
                result.append(CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side))
            }
        }
        return result
    }

    private func drawSizeLabel(for rect: CGRect) {
        let pixels = CaptureGeometry.pixelRect(rect, scale: panel.geometry.scale)
        drawBadge("\(Int(pixels.width)) × \(Int(pixels.height))", above: rect)
    }

    private func drawBadge(_ text: String, above rect: CGRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.shelfHUD,
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let padding: CGFloat = 5
        var origin = CGPoint(x: rect.minX, y: rect.minY - size.height - padding * 2 - 4)
        if origin.y < bounds.minY { origin = CGPoint(x: rect.minX, y: rect.maxY + 4) }
        let background = NSRect(x: origin.x, y: origin.y,
                                width: size.width + padding * 2, height: size.height + padding)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: background, xRadius: 4, yRadius: 4).fill()
        text.draw(at: CGPoint(x: background.minX + padding, y: background.minY + padding / 2),
                  withAttributes: attributes)
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        session.begin(at: capturePoint(of: event))
    }

    override func mouseDragged(with event: NSEvent) {
        session.drag(to: capturePoint(of: event))
    }

    override func mouseUp(with event: NSEvent) {
        session.end(at: capturePoint(of: event))
    }

    override func mouseExited(with event: NSEvent) {
        if case .idle = session.phase { session.clearSnap() }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRequestCancel?()
    }

    override func mouseMoved(with event: NSEvent) {
        guard case .idle = session.phase else { return }
        session.drag(to: capturePoint(of: event))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }
}
