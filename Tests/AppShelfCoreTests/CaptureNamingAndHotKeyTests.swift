import Foundation
import Testing

@testable import AppShelfCore

/// File names for saved captures.
struct CaptureFilenameTests {
    private var moment: Date {
        var components = DateComponents()
        components.year = 2026; components.month = 9; components.day = 19
        components.hour = 6; components.minute = 30; components.second = 5
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar.date(from: components)!
    }

    @Test("模板里的日期标记被展开，其余字符原样保留")
    func templateExpandsDateTokens() throws {
        let zone = TimeZone(secondsFromGMT: 8 * 3600)!
        #expect(CaptureFilename.makeName(template: "ScreenShot-yyyy-MM-dd-HH-mm-ss",
                                         date: moment, timeZone: zone)
                == "ScreenShot-2026-09-19-06-30-05")
        #expect(CaptureFilename.makeName(template: "评审-yy-MM-dd", date: moment, timeZone: zone)
                == "评审-26-09-19")
        // Single letters are not tokens, so a word that happens to contain one survives.
        #expect(CaptureFilename.makeName(template: "morning", date: moment, timeZone: zone) == "morning")
    }

    @Test("路径分隔符和上跳不会留在文件名里")
    func sanitizeRemovesPathSeparators() throws {
        // The template is user input, and a name is not allowed to walk out of the folder.
        #expect(CaptureFilename.sanitize("../../../etc/passwd") == "...etcpasswd")
        #expect(CaptureFilename.sanitize("a:b/c\\d") == "abcd")
        #expect(CaptureFilename.sanitize("   ") == "ScreenShot")
    }

    @Test("同一秒内的第二次截图追加序号，不覆盖第一次")
    func conflictAppendsCounter() throws {
        var taken = Set(["截图.png"])
        let name = CaptureFilename.resolveConflict(base: "截图", fileExtension: "png") {
            taken.contains($0)
        }
        #expect(name == "截图 (2).png")
        taken.insert(name)
        #expect(CaptureFilename.resolveConflict(base: "截图", fileExtension: "png") {
            taken.contains($0)
        } == "截图 (3).png")
        #expect(CaptureFilename.resolveConflict(base: "自由", fileExtension: "png") { _ in false }
                == "自由.png")
    }

    @Test("JPEG 落盘扩展名是 jpg")
    func jpegUsesJpgExtension() throws {
        #expect(CaptureFileFormat.jpeg.fileExtension == "jpg")
        #expect(CaptureFileFormat.png.fileExtension == "png")
    }

    @Test("首选项缺字段时仍可解码，字段用默认值补齐")
    func preferencesTolerateMissingKeys() throws {
        // An older payload must not reset the user's choices; a missing key means the
        // default, not a failed decode.
        let partial = Data(#"{"format":"jpeg"}"#.utf8)
        let decoded = try JSONDecoder().decode(CapturePreferences.self, from: partial)
        #expect(decoded.format == .jpeg)
        #expect(decoded.autoSave)
        #expect(decoded.fileNameTemplate == CaptureFilename.defaultTemplate)
    }
}

/// Per-command capture shortcuts.
struct CaptureHotKeyTests {
    @Test("停用的截图快捷键穿过存储仍然是停用")
    func disabledCaptureShortcutSurvivesRoundTrip() throws {
        var set = CaptureShortcutSet.fallback
        set.set(.disabled, for: .region)
        let data = try #require(CaptureShortcutCodec.encode(set))
        guard case .stored(let decoded) = CaptureShortcutCodec.decode(data) else {
            Issue.record("a stored shortcut set must not decode as unset")
            return
        }
        #expect(!decoded.hotKey(for: .region).isEnabled)
    }

    @Test("旧存储里缺失的新命令回退到默认组合")
    func newActionMissingFromOldPayloadFallsBack() throws {
        let legacy = Data(#"{"region":{"keyCode":46,"carbonModifiers":256,"display":"⌘N"}}"#.utf8)
        guard case .stored(let set) = CaptureShortcutCodec.decode(legacy) else {
            Issue.record("legacy payload should decode")
            return
        }
        #expect(set.hotKey(for: .region).display == "⌘N")
        #expect(set.hotKey(for: .window) == CaptureAction.fallbackShortcut(for: .window))
    }

    @Test("损坏的存储被判为不可读，不静默交回默认值")
    func unreadablePayloadIsReported() throws {
        switch CaptureShortcutCodec.decode(Data("not json".utf8)) {
        case .unreadable: break
        case let .stored(other): Issue.record("garbage decoded as \(other)")
        case .unset: Issue.record("garbage must not look like nothing was stored")
        }
        #expect(CaptureShortcutCodec.decode(nil) == .unset)
    }

    @Test("两个命令抢同一个组合键时被点名")
    func conflictingShortcutsAreReported() throws {
        var set = CaptureShortcutSet.fallback
        let shared = HotKey(keyCode: 19, carbonModifiers: CarbonModifier.command | CarbonModifier.shift,
                            display: "⌘⇧2")
        set.set(shared, for: .region)
        set.set(shared, for: .window)
        let conflicts = set.conflictingActions()
        #expect(conflicts.contains(.region))
        #expect(conflicts.contains(.window))
        // A switched-off shortcut cannot collide: two disabled entries share the sentinel.
        var quiet = CaptureShortcutSet.fallback
        quiet.set(.disabled, for: .region)
        quiet.set(.disabled, for: .window)
        #expect(quiet.conflictingActions().isEmpty)
    }

    @Test("默认组合避开系统截图键")
    func fallbacksAvoidSystemScreenshotKeys() throws {
        // ⌘⇧3 / ⌘⇧4 / ⌘⇧5 belong to Screen Shot.app and stay with it; ours sit on the same
        // number row under Option instead.
        let system = [(20, CarbonModifier.command | CarbonModifier.shift),
                      (21, CarbonModifier.command | CarbonModifier.shift),
                      (23, CarbonModifier.command | CarbonModifier.shift)]
        for (_, shortcut) in CaptureShortcutSet.fallback.shortcuts {
            #expect(shortcut.isEnabled)
            for pair in system {
                #expect(!(shortcut.keyCode == pair.0 && shortcut.carbonModifiers == pair.1))
            }
        }
        #expect(Set(CaptureShortcutSet.fallback.shortcuts.map { $0.shortcut.keyCode }).count == 3)
    }
}
