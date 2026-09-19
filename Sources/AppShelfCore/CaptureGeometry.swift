import CoreGraphics
import Foundation

/// The three coordinate spaces a capture crosses, named so a `CGRect` cannot be passed as
/// the wrong one by accident.
///
/// - `appKit` — global, **bottom-left** origin, y grows up, points. What `NSScreen.frame`,
///   `NSEvent.mouseLocation` and `NSWindow.setFrame` speak.
/// - `capture` — global, **top-left** origin, y grows down, points. Everything in this
///   module works here, because `CGWindowListCopyWindowInfo` and `SCWindow.frame` report
///   window bounds that way and a selection's "top edge" is its `minY`.
/// - `panel` — local to one display's top-left corner, y grows down, points. What the
///   overlay view draws in, and what a frozen snapshot's pixels are derived from.
///
/// Conversions happen once, at the edges. Verified on a 1800x1169 @2x panel: a menu-bar
/// window at `Y=0, H=39` in `appKit` terms is `y=1130`, and `SCWindow.frame` for a window
/// sitting under the menu bar reads `Y=39` — the same top-left space as the window list.
public enum CaptureSpace {
    /// The same rect seen from the other global space. Its own inverse.
    public static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// A point, not a rect: `flip` of a zero-size rect would move it to the other origin.
    public static func flip(point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }
}

/// Geometry of one display. `frame` is in `appKit` space because that is where the system
/// reports it; `captureFrame` is the same rect in the space the session reasons in.
public struct CaptureDisplayGeometry: Equatable, Sendable {
    public var id: UInt32
    public var frame: CGRect
    /// Pixels per point, so 2 on a Retina panel.
    public var scale: CGFloat
    public var isMain: Bool

    public init(id: UInt32, frame: CGRect, scale: CGFloat, isMain: Bool = false) {
        self.id = id
        self.frame = frame
        self.scale = scale
        self.isMain = isMain
    }

    /// Pixel dimensions of the panel's framebuffer, which is what a capture comes back as.
    ///
    /// Derived from the point size and `scale`, never from `SCDisplay.width`: that property
    /// reads like pixels and is points, which silently produces a 1x image on a Retina panel.
    public var pixelSize: CGSize {
        CGSize(width: (frame.width * scale).rounded(), height: (frame.height * scale).rounded())
    }

    public func captureFrame(primaryHeight: CGFloat) -> CGRect {
        CaptureSpace.flip(frame, primaryHeight: primaryHeight)
    }

    public static func == (lhs: CaptureDisplayGeometry, rhs: CaptureDisplayGeometry) -> Bool {
        lhs.id == rhs.id && lhs.scale == rhs.scale && lhs.isMain == rhs.isMain
            && lhs.frame.origin == rhs.frame.origin && lhs.frame.size == rhs.frame.size
    }
}

/// Geometry of one on-screen window, in `capture` space.
public struct CaptureWindowGeometry: Equatable, Sendable {
    public var id: UInt64
    public var frame: CGRect
    /// A title or owner worth showing in the highlight badge.
    public var label: String

    public init(id: UInt64, frame: CGRect, label: String = "") {
        self.id = id
        self.frame = frame
        self.label = label
    }

    /// Zero-area windows can never be a capture target.
    public var isCapturable: Bool { frame.width >= 1 && frame.height >= 1 }

    public static func == (lhs: CaptureWindowGeometry, rhs: CaptureWindowGeometry) -> Bool {
        lhs.id == rhs.id && lhs.frame.origin == rhs.frame.origin && lhs.frame.size == rhs.frame.size
    }
}

public enum CaptureGeometry {
    /// Positive width and height anchored at the corner the drag started from.
    ///
    /// `CGRect.standardized` is newer than this project's deployment target, and dragging
    /// towards the top-left produces negative dimensions either way.
    public static func normalized(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + min(rect.width, 0),
               y: rect.minY + min(rect.height, 0),
               width: abs(rect.width),
               height: abs(rect.height))
    }

    /// A `capture` rect expressed relative to one panel's top-left corner.
    public static func panelRect(_ capture: CGRect, in panel: CaptureDisplayGeometry,
                                primaryHeight: CGFloat) -> CGRect {
        let origin = panel.captureFrame(primaryHeight: primaryHeight).origin
        return normalized(capture).offsetBy(dx: -origin.x, dy: -origin.y)
    }

    /// The inverse: a panel-local rect back into `capture` space.
    public static func captureRect(_ panel: CGRect, of display: CaptureDisplayGeometry,
                                   primaryHeight: CGFloat) -> CGRect {
        let origin = display.captureFrame(primaryHeight: primaryHeight).origin
        return normalized(panel).offsetBy(dx: origin.x, dy: origin.y)
    }

    /// Panel-local points → snapshot pixels. Same origin and axis, so this is a scale.
    public static func pixelRect(_ panel: CGRect, scale: CGFloat) -> CGRect {
        let source = normalized(panel)
        return CGRect(x: (source.minX * scale).rounded(),
                      y: (source.minY * scale).rounded(),
                      width: max(1, (source.width * scale).rounded()),
                      height: max(1, (source.height * scale).rounded()))
    }

    public static func panelRect(fromPixel pixel: CGRect, scale: CGFloat) -> CGRect {
        guard scale > 0 else { return pixel }
        return CGRect(x: pixel.minX / scale, y: pixel.minY / scale,
                      width: pixel.width / scale, height: pixel.height / scale)
    }

    /// The pixel region to crop out of one panel's snapshot.
    ///
    /// Clamped on both axes: `CGImage.cropping(to:)` returns nil for an out-of-bounds rect,
    /// and a drag can push a selection a point past the panel edge.
    public static func cropRect(panelSelection: CGRect, in display: CaptureDisplayGeometry) -> CGRect {
        let pixels = pixelRect(panelSelection, scale: display.scale)
        let size = display.pixelSize
        let minX = min(max(0, pixels.minX), max(0, size.width - 1))
        let minY = min(max(0, pixels.minY), max(0, size.height - 1))
        let maxX = min(size.width, max(minX + 1, pixels.maxX))
        let maxY = min(size.height, max(minY + 1, pixels.maxY))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Keeps `rect` inside `bounds`, preserving its size wherever it fits.
    public static func clamp(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        let source = normalized(rect)
        guard source.width <= bounds.width, source.height <= bounds.height else {
            return CGRect(origin: bounds.origin, size: bounds.size)
        }
        var result = source
        result.origin.x = min(max(result.minX, bounds.minX), bounds.maxX - result.width)
        result.origin.y = min(max(result.minY, bounds.minY), bounds.maxY - result.height)
        return result
    }

    /// The panel owning `point`, measured against a 1pt probe.
    ///
    /// `frame.contains` is exclusive on the far edge, so a cursor parked exactly on the seam
    /// between two panels belongs to neither — and the overlay has to be on some panel.
    public static func display(covering point: CGPoint, in displays: [CaptureDisplayGeometry],
                               primaryHeight: CGFloat) -> CaptureDisplayGeometry? {
        let probe = CGRect(x: point.x - 0.5, y: point.y - 0.5, width: 1, height: 1)
        let hits = displays.filter { $0.captureFrame(primaryHeight: primaryHeight).intersects(probe) }
        return hits.max { overlap($0.captureFrame(primaryHeight: primaryHeight), probe)
                        < overlap($1.captureFrame(primaryHeight: primaryHeight), probe) }
    }

    /// The panel holding most of `rect`, so a crop knows which snapshot to cut from.
    public static func display(containing rect: CGRect, in displays: [CaptureDisplayGeometry],
                               primaryHeight: CGFloat) -> CaptureDisplayGeometry? {
        displays.max { overlap($0.captureFrame(primaryHeight: primaryHeight), rect) < overlap($1.captureFrame(primaryHeight: primaryHeight), rect) }
    }

    /// The smallest window containing the point, ignoring stacking order.
    ///
    /// Used by the highlight that follows the pointer: when windows overlap, the smaller one
    /// is what the user means, and a maximised background window that always contains the
    /// cursor would otherwise win every time.
    public static func tightestWindow(at point: CGPoint,
                                      candidates: [CaptureWindowGeometry]) -> CaptureWindowGeometry? {
        let hits = candidates.filter { $0.isCapturable && $0.frame.contains(point) }
        return hits.min { area($0.frame) < area($1.frame) }
    }

    public static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        area(intersect(a, b))
    }

    private static func intersect(_ a: CGRect, _ b: CGRect) -> CGRect {
        let rect = a.intersection(b)
        return rect.isNull ? .zero : rect
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        max(0, rect.width) * max(0, rect.height)
    }
}

/// Which part of a selection is being grabbed. Names refer to the screen, so in this
/// module's `capture` space `top` is the smaller y.
public enum CaptureHandle: String, CaseIterable, Sendable {
    case top, bottom, left, right
    case topLeft, topRight, bottomLeft, bottomRight
    case body

    /// How far outside the rect a pointer still counts as grabbing an edge, in points.
    public static let grabDistance: CGFloat = 8

    public static func hit(_ point: CGPoint, in rect: CGRect) -> CaptureHandle? {
        let source = CaptureGeometry.normalized(rect)
        let expanded = source.insetBy(dx: -grabDistance, dy: -grabDistance)
        guard expanded.contains(point) else { return nil }
        if !source.contains(point) {
            let nearLeft = point.x < source.minX + grabDistance
            let nearRight = point.x > source.maxX - grabDistance
            let nearTop = point.y < source.minY + grabDistance
            let nearBottom = point.y > source.maxY - grabDistance
            if nearLeft, nearTop { return .topLeft }
            if nearRight, nearTop { return .topRight }
            if nearLeft, nearBottom { return .bottomLeft }
            if nearRight, nearBottom { return .bottomRight }
            if nearLeft { return .left }
            if nearRight { return .right }
            if nearTop { return .top }
            if nearBottom { return .bottom }
        }
        return .body
    }
}

public enum CaptureResize {
    public static func move(_ rect: CGRect, by delta: CGSize, bounds: CGRect) -> CGRect {
        let moved = CGRect(x: rect.minX + delta.width, y: rect.minY + delta.height,
                           width: rect.width, height: rect.height)
        return CaptureGeometry.clamp(moved, to: bounds)
    }

    /// Grows or shrinks `rect` by moving the edges `handle` owns.
    ///
    /// `delta` is measured from where those edges were in `start`, so the grabbed edge
    /// tracks the pointer exactly and dragging past the opposite edge flips the selection
    /// instead of producing a negative size.
    public static func delta(from start: CGRect, to point: CGPoint, handle: CaptureHandle) -> CGSize {
        var width: CGFloat = 0
        var height: CGFloat = 0
        switch handle {
        case .left, .topLeft, .bottomLeft: width = point.x - start.minX
        case .right, .topRight, .bottomRight: width = point.x - start.maxX
        default: break
        }
        switch handle {
        case .top, .topLeft, .topRight: height = point.y - start.minY
        case .bottom, .bottomLeft, .bottomRight: height = point.y - start.maxY
        default: break
        }
        return CGSize(width: width, height: height)
    }

    public static func resize(_ rect: CGRect, by delta: CGSize, handle: CaptureHandle,
                              bounds: CGRect, minimum: CGFloat = 1) -> CGRect {
        guard handle != .body else { return rect }
        var left = rect.minX, top = rect.minY
        var right = rect.maxX, bottom = rect.maxY
        if handle.movesLeftEdge { left += delta.width }
        if handle.movesRightEdge { right += delta.width }
        if handle.movesTopEdge { top += delta.height }
        if handle.movesBottomEdge { bottom += delta.height }
        let result = CGRect(x: min(left, right), y: min(top, bottom),
                            width: max(minimum, abs(right - left)),
                            height: max(minimum, abs(bottom - top)))
        return CaptureGeometry.clamp(result, to: bounds)
    }
}

private extension CaptureHandle {
    var movesLeftEdge: Bool { self == .left || self == .topLeft || self == .bottomLeft }
    var movesRightEdge: Bool { self == .right || self == .topRight || self == .bottomRight }
    var movesTopEdge: Bool { self == .top || self == .topLeft || self == .topRight }
    var movesBottomEdge: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
}
