import Foundation

/// What the capture is pointed at.
public enum CaptureTarget: String, CaseIterable, Codable, Equatable, Sendable {
    /// A rectangle the user drags out.
    case region
    /// The window under the pointer, picked from the on-screen window list.
    case window
    /// A whole display.
    case display
}

/// Where the finished image goes.
public enum CaptureDestination: String, CaseIterable, Codable, Equatable, Sendable {
    case pasteboard
    case file
}

/// Persisted capture choices. Every field has a default the shipped app already uses, so
/// an older payload that lacks a key decodes instead of being thrown away.
public struct CapturePreferences: Codable, Equatable, Sendable {
    public var format: CaptureFileFormat
    public var jpegQuality: Double
    public var autoSave: Bool
    public var copyAfterSave: Bool
    public var playSound: Bool
    /// Snaps the pointer-following highlight to the window underneath.
    public var highlightWindows: Bool
    /// Dims the frozen screen behind the selection. 0 keeps the screen live-looking.
    public var dimming: Double
    public var saveDirectory: String?
    public var fileNameTemplate: String

    /// Decodes field by field so a payload written by an older build keeps the choices it did
    /// have, instead of throwing and resetting everything.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CapturePreferences()
        // `try?` over `decode` rather than `decodeIfPresent`: a missing key and a stored
        // default are the same answer here, and the double optional the latter produces
        // would need unwrapping twice.
        format = (try? container.decode(CaptureFileFormat.self, forKey: .format)) ?? defaults.format
        jpegQuality = (try? container.decode(Double.self, forKey: .jpegQuality)) ?? defaults.jpegQuality
        autoSave = (try? container.decode(Bool.self, forKey: .autoSave)) ?? defaults.autoSave
        copyAfterSave = (try? container.decode(Bool.self, forKey: .copyAfterSave)) ?? defaults.copyAfterSave
        playSound = (try? container.decode(Bool.self, forKey: .playSound)) ?? defaults.playSound
        highlightWindows = (try? container.decode(Bool.self, forKey: .highlightWindows)) ?? defaults.highlightWindows
        dimming = (try? container.decode(Double.self, forKey: .dimming)) ?? defaults.dimming
        fileNameTemplate = (try? container.decode(String.self, forKey: .fileNameTemplate)) ?? defaults.fileNameTemplate
        saveDirectory = try? container.decode(String.self, forKey: .saveDirectory)
    }

    public init(format: CaptureFileFormat = .png,
                jpegQuality: Double = 0.92,
                autoSave: Bool = true,
                copyAfterSave: Bool = true,
                playSound: Bool = true,
                highlightWindows: Bool = true,
                dimming: Double = 0.35,
                saveDirectory: String? = nil,
                fileNameTemplate: String = CaptureFilename.defaultTemplate) {
        self.format = format
        self.jpegQuality = jpegQuality
        self.autoSave = autoSave
        self.copyAfterSave = copyAfterSave
        self.playSound = playSound
        self.highlightWindows = highlightWindows
        self.dimming = dimming
        self.saveDirectory = saveDirectory
        self.fileNameTemplate = fileNameTemplate
    }
}

public enum CaptureFileFormat: String, CaseIterable, Codable, Equatable, Sendable {
    case png
    case jpeg

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    /// The pasteboard type a captured image is written under.
    public var pasteboardType: String {
        switch self {
        case .png: return "public.png"
        case .jpeg: return "public.jpeg"
        }
    }
}

public enum CaptureFilename {
    /// The only tokens a template may contain. Everything else is literal, which is what
    /// makes a prefix like `需求-` workable.
    public static let tokens = ["yyyy", "yy", "MM", "dd", "HH", "mm", "ss"]

    public static let defaultTemplate = "ScreenShot-yyyy-MM-dd-HH-mm-ss"

    /// Builds a file name from the template.
    ///
    /// Substituted by hand rather than handed to `DateFormatter.dateFormat`: as a format
    /// string, `ScreenShot` is a run of date symbols (`S` is fractional seconds) and comes
    /// back as digits, so every literal would need quoting. Two-character tokens are the
    /// smallest accepted, so an ordinary word keeps its letters.
    public static func makeName(template: String = defaultTemplate,
                               date: Date,
                               timeZone: TimeZone = .current,
                               locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone

        var result = ""
        var index = template.startIndex
        while index < template.endIndex {
            if let token = tokens.first(where: { template[index...].hasPrefix($0) }) {
                formatter.dateFormat = token
                result += formatter.string(from: date)
                index = template.index(index, offsetBy: token.count)
            } else {
                var end = template.index(after: index)
                while end < template.endIndex,
                      !tokens.contains(where: { template[end...].hasPrefix($0) }) {
                    end = template.index(after: end)
                }
                result += String(template[index..<end])
                index = end
            }
        }
        return sanitize(result)
    }

    /// Strips what a POSIX file name cannot hold, and anything that would let a template
    /// escape the save directory.
    public static func sanitize(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\\0:<>|?*\"\n\r\t")
        let trimmed = String(name.unicodeScalars.filter { !banned.contains($0) })
            .replacingOccurrences(of: "..", with: ".")
            .trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "ScreenShot" : trimmed
    }

    /// Appends ` (2)`, ` (3)`… until `exists` says the base name is free.
    ///
    /// A second capture in the same second is normal — two windows, or a shot the user
    /// took again by hand — and silently overwriting the first one is unrecoverable.
    public static func resolveConflict(base: String, fileExtension: String,
                                       exists: (String) -> Bool) -> String {
        let name = base.isEmpty ? "ScreenShot" : base
        if !exists("\(name).\(fileExtension)") { return "\(name).\(fileExtension)" }
        for suffix in stride(from: 2, through: 999, by: 1) {
            let candidate = "\(name) (\(suffix)).\(fileExtension)"
            if !exists(candidate) { return candidate }
        }
        // 998 collisions in one second means the clock or the folder is wrong; a timestamp
        // with nanoseconds still cannot collide, and stays inside the directory.
        return "\(name)-\(UUID().uuidString.prefix(8)).\(fileExtension)"
    }
}
