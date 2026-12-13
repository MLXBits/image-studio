import SwiftUI

/// A Settings list of entries the user edits: a click or ↑/↓ selects, Return or a
/// double-click edits, Delete removes (through the caller's confirm), and each row
/// has a context menu (HIG-W6-23). Shared by the LoRA library and the stacks.
struct SettingsEditableList<Item: Identifiable, Row: View, RowMenu: View>: View {
    let items: [Item]
    @Binding var selection: Set<Item.ID>
    let onEdit: (Item) -> Void
    /// Nil for an item that can't be removed now.
    let onDelete: (Item) -> (() -> Void)?
    @ViewBuilder let menu: (Item) -> RowMenu
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        List(selection: $selection) {
            ForEach(items) { item in
                row(item)
            }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds()
        .contextMenu(forSelectionType: Item.ID.self) { ids in
            if let item = single(ids) {
                menu(item)
            }
        } primaryAction: { ids in
            if let item = single(ids) {
                onEdit(item)
            }
        }
        .onDeleteCommand {
            if let item = single(selection) {
                onDelete(item)?()
            }
        }
    }

    private func single(_ ids: Set<Item.ID>) -> Item? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return items.first { $0.id == id }
    }
}
