import AppKit
import Foundation

import AppShelfCore

/// What the pointer is doing to the selection.
enum CaptureDragPhase: Equatable {
    /// Nothing dragged yet; the highlight follows the window under the cursor.
    case idle
    case creating(start: CGPoint)
    case moving(last: CGPoint)
    /// `start` is the rect as it was when the edge was grabbed.
    case resizing(handle: CaptureHandle, start: CGRect)
    case settled
}

/// State of one capture session, held apart from the windows that draw it.
///
/// The overlay spans every panel and each panel's view renders the same selection, so the
/// selection lives in one place in `capture` space — see `CaptureSpace` for why that space
/// and not AppKit's. A view translates it into panel-local coordinates at draw time.
@MainActor
final class CaptureSession {
    let freeze: CaptureFreeze
    let target: CaptureTarget

    private(set) var selection: CGRect?
    private(set) var phase: CaptureDragPhase = .idle
    private(set) var snappedWindow: CaptureWindowGeometry?

    /// Fires whenever drawn state changed, so every panel view repaints from one source.
    var oninvalidate: (() -> Void)?

    private let panels: [FrozenPanel]

    init(freeze: CaptureFreeze, target: CaptureTarget) {
        self.freeze = freeze
        self.target = target
        self.panels = freeze.panels
    }

    /// Everything the selection may occupy, in capture space.
    var bounds: CGRect {
        let height = freeze.primaryHeight
        return panels.map { $0.geometry.captureFrame(primaryHeight: height) }
            .reduce(CGRect.null) { $0.union($1) }
            .standardizedOrNull
    }

    var pendingRect: CGRect? {
        if let selection, selection.width > 1, selection.height > 1 { return selection }
        switch target {
        case .window: return snappedWindow?.frame
        case .display: return display(under: freeze.cursor)?.frame ?? bounds
        case .region: return nil
        }
    }

    func display(under point: CGPoint) -> CaptureDisplayGeometry? {
        CaptureGeometry.display(covering: point, in: panels.map(\.geometry),
                               primaryHeight: freeze.primaryHeight)
    }

    func begin(at point: CGPoint) {
        if let rect = selection, let handle = CaptureHandle.hit(point, in: rect) {
            phase = handle == .body ? .moving(last: point) : .resizing(handle: handle, start: rect)
            invalidate()
            return
        }
        phase = .creating(start: point)
        selection = CGRect(origin: point, size: .zero)
        snappedWindow = nil
        invalidate()
    }

    func drag(to point: CGPoint) {
        switch phase {
        case .creating(let start):
            selection = CaptureGeometry.normalized(
                CGRect(x: start.x, y: start.y, width: point.x - start.x, height: point.y - start.y))
        case .moving(let last):
            if let rect = selection {
                selection = CaptureResize.move(rect, by: CGSize(width: point.x - last.x,
                                                               height: point.y - last.y),
                                              bounds: bounds)
                phase = .moving(last: point)
            }
        case .resizing(let handle, let start):
            selection = CaptureResize.resize(start,
                                             by: CaptureResize.delta(from: start, to: point, handle: handle),
                                             handle: handle, bounds: bounds)
        case .idle, .settled:
            guard target != .region else { return }
            snapWindow(at: point)
        }
        invalidate()
    }

    func end(at point: CGPoint) {
        // A click that never dragged is a pick, not a zero-area selection.
        if case .creating(let start) = phase, abs(point.x - start.x) < 2, abs(point.y - start.y) < 2 {
            if target == .window {
                selectWindow(at: point)
            } else {
                selection = nil
                phase = .idle
                snapWindow(at: point)
            }
            invalidate()
            return
        }
        phase = .settled
        if target == .window, let rect = selection {
            selectWindow(at: CGPoint(x: rect.midX, y: rect.midY))
        }
        invalidate()
    }

    /// The pointer left the panel, so nothing is offered as a snap target.
    func clearSnap() {
        guard case .idle = phase else { return }
        snappedWindow = nil
        invalidate()
    }

    func snapWindow(at point: CGPoint) {
        snappedWindow = CaptureGeometry.tightestWindow(at: point, candidates: freeze.windows)
        invalidate()
    }

    /// Arrow-key nudging. One point at a time, ten with Shift.
    func nudge(by delta: CGSize) {
        guard let rect = selection else { return }
        selection = CaptureGeometry.clamp(CGRect(x: rect.minX + delta.width, y: rect.minY + delta.height,
                                                 width: rect.width, height: rect.height), to: bounds)
        invalidate()
    }

    /// Grows or shrinks around the centre, for the keyboard size steppers.
    func scale(by delta: CGSize) {
        guard let rect = selection else { return }
        let resized = CaptureGeometry.clamp(
            CGRect(x: rect.minX - delta.width / 2, y: rect.minY - delta.height / 2,
                   width: max(1, rect.width + delta.width), height: max(1, rect.height + delta.height)),
            to: bounds)
        selection = resized
        invalidate()
    }

    func selectWholeDisplay(under point: CGPoint) {
        selection = display(under: point)?.frame ?? bounds
        snappedWindow = nil
        phase = .settled
        invalidate()
    }

    func selectWindow(at point: CGPoint) {
        snappedWindow = CaptureGeometry.tightestWindow(at: point, candidates: freeze.windows)
        selection = snappedWindow?.frame
        phase = .settled
        invalidate()
    }

    private func invalidate() {
        oninvalidate?()
    }
}

private extension CGRect {
    /// `CGRect.null.union(rect)` is the rect itself, but a union of nothing at all stays
    /// null, and `.null` has infinite negative coordinates that would poison every clamp.
    var standardizedOrNull: CGRect {
        isNull ? .zero : self
    }
}
