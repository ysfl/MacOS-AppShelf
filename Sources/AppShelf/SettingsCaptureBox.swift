import AppKit
import SwiftUI

import AppShelfCore

/// Output choices for the capture commands, and the one permission they need.
extension SettingsView {
    var captureBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                permissionRow

                Divider()

                Picker(selection: $capture.preferences.format) {
                    ForEach(CaptureFileFormat.allCases, id: \.self) { format in
                        Text(format.label).tag(format)
                    }
                } label: {
                    L10nText("capture_format")
                }
                .pickerStyle(.segmented)

                if capture.preferences.format == .jpeg {
                    VStack(alignment: .leading, spacing: 2) {
                        L10nText("capture_quality")
                            .font(.shelfLabel)
                        Slider(value: $capture.preferences.jpegQuality, in: 0.4...1.0)
                        L10nText("capture_quality_value",
                                 args: ["value": "\(Int(capture.preferences.jpegQuality * 100))"])
                            .font(.shelfMeta)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $capture.preferences.autoSave) { L10nText("capture_autosave") }
                    .font(.shelfLabel)
                Toggle(isOn: $capture.preferences.copyAfterSave) { L10nText("capture_copy_after_save") }
                    .font(.shelfLabel)
                    .disabled(!capture.preferences.autoSave)
                Toggle(isOn: $capture.preferences.playSound) { L10nText("capture_sound") }
                    .font(.shelfLabel)
                Toggle(isOn: $capture.preferences.highlightWindows) { L10nText("capture_snap_windows") }
                    .font(.shelfLabel)

                VStack(alignment: .leading, spacing: 2) {
                    L10nText("capture_dimming")
                        .font(.shelfLabel)
                    Slider(value: $capture.preferences.dimming, in: 0...0.8)
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    L10nText("capture_directory")
                        .font(.shelfLabel)
                    HStack(spacing: 8) {
                        Text(capture.saveDirectory.path)
                            .font(.shelfCount)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button(L10n.shared.t("capture_choose_directory")) { chooseDirectory() }
                        Button {
                            NSWorkspace.shared.open(capture.saveDirectory)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .accessibilityLabel(L10n.shared.t("capture_open_directory"))
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    L10nText("capture_filename_template")
                        .font(.shelfLabel)
                    TextField(L10n.shared.t("capture_filename_hint"),
                              text: $capture.preferences.fileNameTemplate)
                        .textFieldStyle(.roundedBorder)
                        .font(.shelfCount)
                    L10nText("capture_filename_hint")
                        .font(.shelfMeta)
                        .foregroundStyle(.secondary)
                    L10nText("capture_filename_example",
                             args: ["name": CaptureFilename.makeName(
                                template: capture.preferences.fileNameTemplate, date: Date())])
                        .font(.shelfMeta)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(6)
        } label: {
            L10nText("capture_box_title")
        }
    }

    /// Permission is stated as a fact with a route, not as a footnote: an ad-hoc signed
    /// rebuild can drop the grant, and a screenshot key that does nothing looks like a bug.
    private var permissionRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: CapturePermission.isGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(CapturePermission.isGranted ? AppShelfPalette.success : AppShelfPalette.danger)
                L10nText(CapturePermission.isGranted ? "capture_permission_granted" : "capture_permission_missing")
                    .font(.shelfLabel)
                Spacer(minLength: 0)
                Button(L10n.shared.t("capture_open_settings")) { CapturePermission.openSettings() }
                    .buttonStyle(.borderless)
            }
            L10nText("capture_permission_note")
                .font(.shelfMeta)
                .foregroundStyle(.secondary)
            if CapturePermission.isGranted && !CapturePermission.isVerifiedLive() {
                L10nText("capture_permission_stale")
                    .font(.shelfMeta)
                    .foregroundStyle(AppShelfPalette.danger)
            }
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.title = L10n.shared.t("capture_choose_directory")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = capture.saveDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        capture.preferences.saveDirectory = url.standardizedFileURL.path
    }
}

@MainActor private extension CaptureFileFormat {
    var label: String {
        switch self {
        case .png: return L10n.shared.t("capture_format_png")
        case .jpeg: return L10n.shared.t("capture_format_jpeg")
        }
    }
}
