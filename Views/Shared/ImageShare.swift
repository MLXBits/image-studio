import AppKit

/// The system Share item for AppKit menus (the grid's and the menu model's).
enum ImageShare {
    /// A "Share" item that offers the images at `paths`, with the prompt and
    /// settings removed from each copy when `removeSettings` is true.
    static func menuItem(for paths: [String], removeSettings: Bool) -> NSMenuItem {
        let providers = paths.map { OutgoingImages.itemProvider(for: $0, removeSettings: removeSettings) }
        let picker = NSSharingServicePicker(items: providers)
        let item = picker.standardShareMenuItem
        // A menu item's target is weak; this keeps the picker alive as long as the item.
        item.representedObject = picker
        item.title = String(localized: "Share", comment: "Menu item that shares the selected images")
        return item
    }
}
