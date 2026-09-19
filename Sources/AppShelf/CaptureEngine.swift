import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

import AppShelfCore

/// One panel's frozen pixels, plus the geometry needed to put them back where they came from.
struct FrozenPanel {
    var geometry: CaptureDisplayGeometry
    var screen: NSScreen
    var image: CGImage

    /// The image has to be drawn at the panel's point size, or a 2x snapshot fills four
    /// panels' worth of screen.
    var scaledImage: NSImage {
        let result = NSImage(cgImage: image, size: geometry.frame.size)
        result.isTemplate = false
        return result
    }
}

/// The screen as it looked at one instant: every panel's pixels and the window list.
///
/// `windows` and `cursor` are in `capture` space; `geometry.frame` stays in AppKit space
/// because the overlay windows are placed with it.
///
/// Selection happens against this freeze rather than the live screen, so nothing can move
/// under the crosshair mid-drag and the overlay never has to be excluded from its own
/// capture.
struct CaptureFreeze {
    var panels: [FrozenPanel]
    var windows: [CaptureWindowGeometry]
    /// Height of the panel AppKit puts the origin on, which is the axis the two global
    /// spaces are mirrored around.
    var primaryHeight: CGFloat
    var date: Date
    var cursor: CGPoint

    var displays: [CaptureDisplayGeometry] { panels.map(\.geometry) }

    /// Which panel a selection must be cut from, and where it sits on that panel.
    ///
    /// A selection spanning two displays is cropped from whichever holds most of it: the
    /// alternative is two images, which is not what a screenshot is.
    func cropSource(for rect: CGRect) -> (panel: FrozenPanel, panelRect: CGRect)? {
        guard let geometry = CaptureGeometry.display(containing: rect, in: displays,
                                                    primaryHeight: primaryHeight),
              let panel = panels.first(where: { $0.geometry == geometry }) else { return nil }
        return (panel, CaptureGeometry.panelRect(rect, in: geometry, primaryHeight: primaryHeight))
    }
}

enum CaptureEngineError: Error, Equatable {
    /// Nothing was listable, which is what ScreenCaptureKit does with a real but
    /// not-yet-effective grant.
    case noDisplays
    /// A panel was listed by AppKit but not by ScreenCaptureKit.
    case panelUnavailable(UInt32)
}

/// ScreenCaptureKit access, kept to the two places that need it: the list and the pixels.
@MainActor
final class CaptureEngine {
    /// Points per pixel is a property of the panel, not of the image, so both are read
    /// from `NSScreen` in the same pass.
    ///
    /// `SCDisplay.width` and `.height` are *points* despite reading like pixel counts, and
    /// feeding them to `SCStreamConfiguration` produces a 1x image on a Retina panel.
    /// Measured on a 1800x1169 @2x built-in display: `SCDisplay.width == 1800` gave a
    /// 1800x1169 `CGImage`, while `1800 * backingScaleFactor` gave 3600x2338.
    static func displayGeometries() -> [CaptureDisplayGeometry] {
        NSScreen.screens.enumerated().compactMap { index, screen in
            guard let id = displayID(of: screen) else { return nil }
            return CaptureDisplayGeometry(id: id,
                                          frame: screen.frame,
                                          scale: screen.backingScaleFactor,
                                          isMain: index == 0)
        }
    }

    static func displayID(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { UInt32(truncating: $0) }
    }

    /// The panel AppKit puts at the origin: `NSScreen.screens[0]`, whose bottom-left corner
    /// is `(0, 0)` and which anchors the flip of every window-list rect.
    static var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    /// Freezes every panel.
    ///
    /// The window list comes from `SCShareableContent` rather than `CGWindowListCopyWindowInfo`
    /// because the ids have to match the `SCWindow` objects a later window capture is built
    /// from; both report the same Quartz top-left rect in points, so both need the same flip.
    func freeze() async throws -> CaptureFreeze {
        let content = try await content()
        let screens = NSScreen.screens
        let height = Self.primaryHeight

        var panels: [FrozenPanel] = []
        for (index, screen) in screens.enumerated() {
            guard let id = Self.displayID(of: screen) else {
                ShelfLog.capture.error("Panel \(index, privacy: .public) exposes no CGDirectDisplayID; skipped")
                continue
            }
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                ShelfLog.capture.error("Panel \(id, privacy: .public) is listed by AppKit but not by ScreenCaptureKit")
                throw CaptureEngineError.panelUnavailable(id)
            }
            let geometry = CaptureDisplayGeometry(id: id,
                                                  frame: screen.frame,
                                                  scale: screen.backingScaleFactor,
                                                  isMain: index == 0)
            panels.append(FrozenPanel(geometry: geometry,
                                      screen: screen,
                                      image: try await capture(display, scale: geometry.scale)))
        }
        guard !panels.isEmpty else { throw CaptureEngineError.noDisplays }

        // SCWindow.frame is already top-left origin in points, which is this module's
        // `capture` space, so it is taken as-is. Layer 0 is an ordinary window: anything
        // higher is the menu bar, a panel, or this app's own overlay, anything lower is the
        // desktop and its icons.
        let windows = content.windows.compactMap { window -> CaptureWindowGeometry? in
            guard window.windowLayer == 0, window.isOnScreen, window.frame.width >= 1 else { return nil }
            return CaptureWindowGeometry(id: UInt64(window.windowID),
                                         frame: window.frame,
                                         label: window.title ?? "")
        }

        return CaptureFreeze(panels: panels,
                             windows: windows,
                             primaryHeight: height,
                             date: Date(),
                             cursor: CaptureSpace.flip(point: NSEvent.mouseLocation, primaryHeight: height))
    }

    /// Read from a nonisolated context: `SCShareableContent` is not `Sendable`, so awaiting
    /// it straight into main-actor code is what the compiler objects to, not the call itself.
    private nonisolated static func fetchContent() async throws -> SendableShareableContent {
        try await SendableShareableContent(content: SCShareableContent.current)
    }

    private func content() async throws -> SCShareableContent {
        do {
            return try await Self.fetchContent().content
        } catch {
            ShelfLog.capture.error("SCShareableContent failed: \(error.localizedDescription, privacy: .public)")
            throw CaptureError.contentUnavailable
        }
    }

    private func capture(_ display: SCDisplay, scale: CGFloat) async throws -> CGImage {
        let config = SCStreamConfiguration()
        config.width = Int((CGFloat(display.width) * scale).rounded())
        config.height = Int((CGFloat(display.height) * scale).rounded())
        config.showsCursor = false

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let box: SendableCGImage
        do {
            box = try await withCheckedThrowingContinuation { continuation in
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
                    if let image {
                        continuation.resume(returning: SendableCGImage(image: image))
                    } else {
                        continuation.resume(throwing: error ?? CaptureError.contentUnavailable)
                    }
                }
            }
        } catch {
            ShelfLog.capture.error("Capture of panel \(display.displayID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            throw CaptureError.contentUnavailable
        }

        guard box.image.width > 1, box.image.height > 1 else { throw CaptureError.contentUnavailable }
        return box.image
    }
}

/// Carries an immutable `CGImage` across the completion-handler boundary.
///
/// `CGImage` is not `Sendable` in Swift 6 strict mode even though its contents cannot
/// change, and ScreenCaptureKit calls back on a queue of its own choosing. The handler runs
/// exactly once per call, which is what makes the unchecked conformance sound rather than a
/// way of silencing the compiler.
struct SendableCGImage: @unchecked Sendable {
    let image: CGImage
}

/// The same escape hatch for the shareable-content object, which is immutable once read.
struct SendableShareableContent: @unchecked Sendable {
    let content: SCShareableContent
}
