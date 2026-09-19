import AppKit
import SwiftUI

import AppShelfCore

/// The quick tool row's editor: which tools show, in what order, and which apps were pinned.
///
/// Extracted from `SettingsView`, which had grown past the file-size target.
extension SettingsView {
    /// Built-ins and user tools that are currently hidden from the sidebar.
    var hiddenTools: [QuickToolItem] {
        quickTools.allItems.filter { !quickTools.isEnabled($0.id) }
    }

    var quickToolsBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                // Visible tools follow the stored order; the arrows move one slot.
                ForEach(quickTools.items) { item in
                    HStack(spacing: 8) {
                        toolGlyph(for: item)
                            .frame(width: 16)
                            .accessibilityHidden(true)

                        Text(item.title)
                            .font(.shelfCaption)
                            .lineLimit(1)

                        Spacer(minLength: 0)

                        Button {
                            quickTools.move(item.id, by: -1)
                        } label: {
                            Image(systemName: "arrow.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(quickTools.items.first?.id == item.id)
                        .accessibilityLabel(L10n.shared.t("上移"))

                        Button {
                            quickTools.move(item.id, by: 1)
                        } label: {
                            Image(systemName: "arrow.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(quickTools.items.last?.id == item.id)
                        .accessibilityLabel(L10n.shared.t("下移"))

                        Button {
                            quickTools.setEnabled(item.id, isEnabled: false)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L10n.shared.t("隐藏"))
                        .help(L10n.shared.t("隐藏"))
                    }
                }

                if quickTools.items.isEmpty {
                    L10nText("还没有显示任何快捷工具")
                        .font(.shelfMeta)
                        .foregroundStyle(.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    L10nText("添加或隐藏")
                        .font(.shelfLabel)

                    ForEach(hiddenTools) { item in
                        HStack(spacing: 8) {
                            Text(item.title)
                                .font(.shelfCaption)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Button(L10n.shared.t("显示")) {
                                quickTools.setEnabled(item.id, isEnabled: true)
                            }
                            .buttonStyle(.borderless)
                            if item.isCustom {
                                Button {
                                    if case .custom(let tool) = item {
                                        quickTools.removeCustom(id: tool.id)
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(L10n.shared.t("删除"))
                                .help(L10n.shared.t("删除"))
                            }
                        }
                    }

                    Button(L10n.shared.t("添加应用为快捷工具…"), action: addQuickToolApp)
                }

                L10nText("快捷工具显示在侧边栏和“全部应用”顶部；可以把常用应用加进来。")
                    .font(.shelfMeta)
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        } label: {
            L10nText("快捷工具")
        }
    }

    @ViewBuilder
    func toolGlyph(for item: QuickToolItem) -> some View {
        if let symbol = item.symbol {
            Image(systemName: symbol)
                .font(.shelfBody)
                .foregroundStyle(.secondary)
        } else if let path = item.path {
            Image(nsImage: IconCache.shared.image(for: path))
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
        } else {
            Image(systemName: "app.dashed")
                .font(.shelfBody)
                .foregroundStyle(.secondary)
        }
    }

    /// Picks a bundle to pin as a quick tool, the same way apps are added to a group.
    func addQuickToolApp() {
        let panel = NSOpenPanel()
        panel.title = L10n.shared.t("添加快捷工具")
        panel.message = L10n.shared.t("选择一个 .app")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.resolvesAliases = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = (Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        quickTools.addCustom(name: name, path: url.standardizedFileURL.path)
    }
}
