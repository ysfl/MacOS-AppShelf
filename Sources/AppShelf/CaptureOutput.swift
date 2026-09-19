import AppKit
import Foundation
import UniformTypeIdentifiers

import AppShelfCore

/// Writes a finished image where the user asked: the pasteboard, a file, or both.
@MainActor
enum CaptureOutput {
    /// Puts the image on the pasteboard as both a bitmap and file-readable data.
    ///
    /// Writing `NSPasteboard.PasteboardType.png` bytes alongside the `NSImage` matters: some
    /// targets read the image, others look for a file they can drag, and a bare `NSImage`
    /// satisfies only the first group.
    static func copy(_ image: CGImage, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        let holder = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        pasteboard.writeObjects([holder])
        if let data = encode(image, format: .png) {
            pasteboard.setData(data, forType: .png)
        }
    }

    static func encode(_ image: CGImage, format: CaptureFileFormat, quality: Double = 0.92) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        switch format {
        case .png:
            return rep.representation(using: .png, properties: [:])
        case .jpeg:
            let clamped = min(max(quality, 0.1), 1)
            return rep.representation(using: .jpeg,
                                      properties: [.compressionFactor: clamped])
        }
    }

    /// Saves under the templated name, never on top of an existing capture.
    static func save(_ image: CGImage, preferences: CapturePreferences,
                     in directory: URL, date: Date) throws -> URL {
        let base = CaptureFilename.makeName(template: preferences.fileNameTemplate, date: date)
        let fileManager = FileManager.default
        let name = CaptureFilename.resolveConflict(base: base, fileExtension: preferences.format.fileExtension) {
            fileManager.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
        let url = directory.appendingPathComponent(name)
        guard let data = encode(image, format: preferences.format, quality: preferences.jpegQuality) else {
            throw CaptureError.saveFailed(L10n.shared.t("capture_error_encode"))
        }
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Asks where to write, for a user who has turned automatic saving off.
    /// Returns nil when the panel was cancelled, which is not a failure.
    static func saveWithPanel(_ image: CGImage, preferences: CapturePreferences,
                              in directory: URL, date: Date) throws -> URL? {
        let panel = NSSavePanel()
        panel.title = L10n.shared.t("capture_save_panel_title")
        panel.nameFieldStringValue = CaptureFilename.makeName(template: preferences.fileNameTemplate,
                                                             date: date)
            + "." + preferences.format.fileExtension
        if let type = UTType(filenameExtension: preferences.format.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.directoryURL = directory
        guard panel.runModal() == .OK, let url = panel.url,
              let data = encode(image, format: preferences.format, quality: preferences.jpegQuality) else {
            return nil
        }
        try data.write(to: url, options: .atomic)
        return url
    }

    static func playShutter() {
        NSSound(named: "Ping")?.play()
    }

}
