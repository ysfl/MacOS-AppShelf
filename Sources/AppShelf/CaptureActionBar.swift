import AppKit
import Foundation

import AppShelfCore

/// The three buttons under a finished selection.
///
/// AppKit rather than SwiftUI: the bar is positioned against a drawn rect inside a
/// non-activating panel, and a hosting view there costs more layout fighting than it saves.
@MainActor
final class CaptureActionBar: NSView {
    private var actions: [ObjectIdentifier: () -> Void] = [:]

    init(onCopy: @escaping () -> Void, onSave: @escaping () -> Void, onCancel: @escaping () -> Void) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        layer?.cornerRadius = 7

        let stack = NSStackView(views: [
            button(symbol: "doc.on.clipboard", titleKey: "capture_copy", action: onCopy),
            button(symbol: "square.and.arrow.down", titleKey: "capture_save", action: onSave),
            button(symbol: "xmark", titleKey: "取消", action: onCancel)
        ])
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not part of this app's windows")
    }

    private func button(symbol: String, titleKey: String, action: @escaping () -> Void) -> NSButton {
        let item = NSButton()
        item.bezelStyle = .texturedRounded
        item.isBordered = false
        item.imagePosition = .imageOnly
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: L10n.shared.t(titleKey))
        item.contentTintColor = .white
        item.target = self
        item.action = #selector(tap(_:))
        item.toolTip = L10n.shared.t(titleKey)
        item.setButtonType(.momentaryChange)
        item.keyEquivalent = ""
        item.translatesAutoresizingMaskIntoConstraints = false
        item.widthAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
        actions[ObjectIdentifier(item)] = action
        return item
    }

    /// The buttons are built by hand, so their closures live in a table instead of selectors.
    @objc private func tap(_ sender: NSButton) {
        actions[ObjectIdentifier(sender)]?()
    }
}
