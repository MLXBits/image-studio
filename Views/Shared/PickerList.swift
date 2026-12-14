import SwiftUI

/// The list inside a picker popover (LoRA picker, Prompt History, Style Templates):
/// ↑/↓ move a selection, Return or a double-click chooses it, Delete removes it where
/// the picker can, Space toggles it where a row is a checkbox, and each row has a context
/// menu (HIG-W6-23). A row keeps its own buttons, so one click still chooses, as in a menu.
///
/// Each row is tagged with its `ID`. The picker's search field moves focus here with ↓.
struct PickerList<ID: Hashable, Content: View, RowMenu: View>: View {
    @Binding private var selection: ID?
    private let isFocused: FocusState<Bool>.Binding
    private let onChoose: (ID) -> Void
    private let onDelete: ((ID) -> Void)?
    /// Space on the selected row, for a list of checkboxes; nil leaves Space alone.
    private let onSpace: ((ID) -> Void)?
    private let menu: (ID) -> RowMenu
    private let content: Content

    var body: some View {
        List(selection: $selection) {
            content
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .focused(isFocused)
        .contextMenu(forSelectionType: ID.self) { ids in
            if let id = ids.first {
                menu(id)
            }
        } primaryAction: { ids in
            if let id = ids.first {
                onChoose(id)
            }
        }
        .onDeleteCommand {
            if let selection, let onDelete {
                onDelete(selection)
            }
        }
        .onKeyPress(.space) {
            guard let selection, let onSpace else { return .ignored }
            onSpace(selection)
            return .handled
        }
    }

    init(
        selection: Binding<ID?>,
        isFocused: FocusState<Bool>.Binding,
        onChoose: @escaping (ID) -> Void,
        onDelete: ((ID) -> Void)? = nil,
        onSpace: ((ID) -> Void)? = nil,
        @ViewBuilder menu: @escaping (ID) -> RowMenu,
        @ViewBuilder content: () -> Content
    ) {
        _selection = selection
        self.isFocused = isFocused
        self.onChoose = onChoose
        self.onDelete = onDelete
        self.onSpace = onSpace
        self.menu = menu
        self.content = content()
    }
}
