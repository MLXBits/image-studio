import AppKit
import SwiftUI

/// The app's one search field: an `NSSearchField`, so it draws the system's search
/// field (magnifier, Clear button, the macOS 26 capsule), clears on Esc, is announced
/// as a search field, and can keep recent searches (HIG-W6-15). Filters live as the
/// user types.
struct SearchField: NSViewRepresentable {
    private let placeholder: String
    @Binding private var text: String
    @Binding private var isFocused: Bool
    private let recentsAutosaveName: String?
    private let controlSize: NSControl.ControlSize
    private let onSubmit: (() -> Void)?
    private let onMoveDown: (() -> Void)?

    /// - Parameters:
    ///   - isFocused: set it true to put the cursor in the field; it goes back to
    ///     false when editing ends.
    ///   - recentsAutosaveName: when set, Return records the search and the
    ///     magnifier's menu lists recent ones, kept across launches under this name.
    ///   - onSubmit: Return, after the search is recorded.
    ///   - onMoveDown: ↓, to move into the results.
    init(
        _ placeholder: String,
        text: Binding<String>,
        isFocused: Binding<Bool> = .constant(false),
        recentsAutosaveName: String? = nil,
        controlSize: NSControl.ControlSize = .regular,
        onSubmit: (() -> Void)? = nil,
        onMoveDown: (() -> Void)? = nil
    ) {
        self.placeholder = placeholder
        _text = text
        _isFocused = isFocused
        self.recentsAutosaveName = recentsAutosaveName
        self.controlSize = controlSize
        self.onSubmit = onSubmit
        self.onMoveDown = onMoveDown
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submitted(_:))
        field.sendsWholeSearchString = true
        field.controlSize = controlSize
        field.font = .systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let recentsAutosaveName {
            field.recentsAutosaveName = recentsAutosaveName
            field.searchMenuTemplate = Self.recentsMenu()
        }
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = placeholder
        if field.stringValue != text {
            field.stringValue = text
        }
        if isFocused, let window = field.window, field.currentEditor() == nil {
            window.makeFirstResponder(field)
        }
    }
}

extension SearchField {
    /// The standard recents menu: a title, the searches, and Clear Recent Searches,
    /// each shown only when there are recent searches (or none, for the empty line).
    private static func recentsMenu() -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, tag: Int) {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.tag = tag
            menu.addItem(entry)
        }
        item(String(localized: "Recent Searches", comment: "Search field menu title"), tag: NSSearchField.recentsTitleMenuItemTag)
        item("", tag: NSSearchField.recentsMenuItemTag)
        let separator = NSMenuItem.separator()
        separator.tag = NSSearchField.recentsTitleMenuItemTag
        menu.addItem(separator)
        item(String(localized: "Clear Recent Searches", comment: "Search field menu item"), tag: NSSearchField.clearRecentsMenuItemTag)
        item(String(localized: "No Recent Searches", comment: "Search field menu item"), tag: NSSearchField.noRecentsMenuItemTag)
        return menu
    }
}

extension SearchField {
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField

        init(parent: SearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_: Notification) {
            parent.isFocused = false
        }

        /// Return, or the Clear button: the field's action. Only Return calls `onSubmit`.
        @objc func submitted(_ field: NSSearchField) {
            parent.text = field.stringValue
            if NSApp.currentEvent?.type == .keyDown {
                parent.onSubmit?()
            }
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.moveDown(_:)), let onMoveDown = parent.onMoveDown {
                onMoveDown()
                return true
            }
            return false
        }
    }
}
