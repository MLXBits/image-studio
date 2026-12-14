import AppKit
import SwiftUI

/// A read-only `NSPathControl` for a folder setting the user can only change
/// with Browse… (the App Store build). It truncates a long path inside itself
/// and gives each component its Finder icon.
struct PathControlView: NSViewRepresentable {
    /// Owns the "Copy Path" menu; a read-only path control has no copy of its own.
    final class Coordinator: NSObject, NSMenuDelegate {
        var path = ""
        let menu = NSMenu()

        override init() {
            super.init()
            menu.delegate = self
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard !path.isEmpty else { return }
            let item = NSMenuItem(
                title: String(localized: "Copy Path", comment: "Path control context menu"),
                action: #selector(copyPath), keyEquivalent: ""
            )
            item.target = self
            menu.addItem(item)
        }

        @objc private func copyPath() {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
    }

    let path: String
    let placeholder: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSPathControl {
        let control = NSPathControl()
        control.pathStyle = .standard
        control.isEditable = false
        control.controlSize = .regular
        control.lineBreakMode = .byTruncatingMiddle
        // Let the row, not the path, decide the width.
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        update(control)
        context.coordinator.path = path
        control.menu = context.coordinator.menu
        return control
    }

    func updateNSView(_ control: NSPathControl, context: Context) {
        context.coordinator.path = path
        update(control)
    }

    /// Takes the width it is offered (never the path's own), at the row's height.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: NSPathControl, context _: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 100, height: 22)
    }

    private func update(_ control: NSPathControl) {
        control.url = path.isEmpty ? nil : URL(fileURLWithPath: path)
        control.placeholderString = placeholder
        control.toolTip = path.isEmpty ? nil : path
        control.setAccessibilityLabel(placeholder)
        control.setAccessibilityValue(path.isEmpty ? nil : path)
    }
}
