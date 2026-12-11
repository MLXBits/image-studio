import AppKit

/// The image menu as an `NSMenu`, for the gallery grid. The SwiftUI surfaces draw
/// the same model with ``ImageMenuView``.
enum ImageMenuNSMenu {
    /// `sections` with a separator between them. `share` makes the Share item;
    /// `command` gives each action's command, and an entry with none is disabled.
    static func menu(
        _ sections: [[ImageMenuEntry]],
        share: () -> NSMenuItem,
        command: (ImageMenuAction) -> (() -> Void)?
    ) -> NSMenu {
        let menu = NSMenu()
        // Enabled or not by `command`, not by the responder chain.
        menu.autoenablesItems = false
        for (index, section) in sections.enumerated() {
            if index > 0 {
                menu.addItem(.separator())
            }
            for entry in section {
                menu.addItem(item(entry, share: share, command: command))
            }
        }
        return menu
    }

    private static func item(
        _ entry: ImageMenuEntry,
        share: () -> NSMenuItem,
        command: (ImageMenuAction) -> (() -> Void)?
    ) -> NSMenuItem {
        if !entry.children.isEmpty {
            let submenu = NSMenu(title: entry.title)
            submenu.autoenablesItems = false
            for child in entry.children {
                submenu.addItem(item(child, share: share, command: command))
            }
            let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            return item
        }
        guard let action = entry.action else { return .separator() }
        let item: NSMenuItem
        if action == .share {
            item = share()
            item.title = entry.title
        } else if let run = command(action) {
            item = NSMenuItem(title: entry.title, perform: run)
        } else {
            item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            item.isEnabled = false
        }
        if let checked = entry.isChecked {
            item.state = checked ? .on : .off
        }
        if let symbol = entry.systemImage {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return item
    }
}
