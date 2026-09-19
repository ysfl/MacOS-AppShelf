import AppKit
import SwiftUI

import AppShelfCore

/// The shortcut section: focus search plus one recorder per capture command.
///
/// Split out of `SettingsView` because the panel was past the file-size target, and adding
/// a section to it would have been charged as growing debt.
extension SettingsView {
    var shortcutBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                L10nText("聚焦搜索快捷键")
                    .font(.shelfLabel)
                ShortcutRecorderView(shortcut: $hotKeys.shortcut,
                                     accessibilityKey: "聚焦搜索快捷键")
                L10nText("按下这个组合键会在任何应用中唤出搜索框，输入后回车即可打开应用。")
                    .font(.shelfMeta)
                    .foregroundStyle(.secondary)
                if hotKeys.registrationFailed {
                    L10nText("系统没有接受这个组合键，可能被其他应用占用了，换一个试试。")
                        .font(.shelfMeta)
                        .foregroundStyle(AppShelfPalette.danger)
                }

                Divider()

                ForEach(CaptureAction.allCases, id: \.rawValue) { action in
                    captureShortcutRow(action)
                }

                if !capture.conflictingActions.isEmpty {
                    L10nText("capture_shortcut_conflict")
                        .font(.shelfMeta)
                        .foregroundStyle(AppShelfPalette.danger)
                }
                if !capture.registrationFailures.isEmpty {
                    L10nText("capture_shortcut_refused")
                        .font(.shelfMeta)
                        .foregroundStyle(AppShelfPalette.danger)
                }
            }
            .padding(6)
        } label: {
            L10nText("快捷键")
        }
    }

    private func captureShortcutRow(_ action: CaptureAction) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: action.symbol)
                    .font(.shelfBody)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                L10nText(action.menuKey)
                    .font(.shelfLabel)
            }
            ShortcutRecorderView(
                shortcut: Binding(
                    get: { capture.shortcuts.hotKey(for: action) },
                    set: { capture.setShortcut($0, for: action) }
                ),
                accessibilityKey: action.menuKey,
                fallback: CaptureAction.fallbackShortcut(for: action)
            )
        }
    }
}
