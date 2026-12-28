import SwiftUI

/// The LoRA panel's library and stacks popover: a LoRA added or removed, a stack applied.
struct LoraLibraryPicker: View {
    /// A row of the picker's list: a saved stack or a library LoRA.
    private enum Row: Hashable {
        case stack(LoraStack.ID)
        case entry(LibraryLora.ID)
    }

    /// "Settings ▸ LoRAs ▸ Stacks", where a stack's LoRAs are edited.
    private static var stacksPath: String {
        SettingsPath.text(.loras, String(localized: "Stacks", comment: "A section of the LoRAs settings tab"))
    }

    let library: LoraLibraryStore
    let family: ModelFamily
    /// The paths in the LoRA list, which may be scrolled out of sight under the
    /// picker: a LoRA already there offers Remove, not Add.
    let addedPaths: Set<String>
    let onAddLibrary: (LibraryLora) -> Void
    let onRemoveLibrary: (LibraryLora) -> Void
    let onApplyStack: (LoraStack) -> Void
    /// Opens Settings ▸ LoRAs on this family. Nil where the picker is already in
    /// Settings (a stack's editor). The panel's way to curate (HIG-W9-02).
    var onEditLibrary: (() -> Void)?
    /// Saves the panel's LoRAs as a new stack. Nil, as `onEditLibrary`.
    var onSaveAsStack: (() -> Void)?

    @Environment(AppSettings.self) private var settings

    /// Whether this family currently routes generation to a ComfyUI server — read from live settings so the picker hides local-disk LoRAs
    /// (which can't be used remote-side) and shows only auto-cataloged server ones when it does.
    private var routedToComfyUI: Bool {
        settings.comfyBackendEnabled[family.id] == true
    }

    @State private var search: String = ""
    /// The row ↑/↓ and Return act on.
    @State private var selection: Row?
    @FocusState private var listFocused: Bool

    private var entries: [LibraryLora] {
        let all = library.visibleEntries(for: family, routedToComfyUI: routedToComfyUI)
        guard !search.isEmpty else { return all }
        let q = search.lowercased()
        return all.filter {
            $0.displayName.lowercased().contains(q)
                || $0.triggerWords.lowercased().contains(q)
                || $0.tags.contains { $0.lowercased().contains(q) }
        }
    }

    private var stacks: [LoraStack] {
        // Unusable stacks stay listed (disabled, see `missingMembers`) so a stale member doesn't make the stack vanish silently.
        let all = library.stacks(for: family)
        guard !search.isEmpty else { return all }
        let q = search.lowercased()
        return all.filter {
            $0.displayName.lowercased().contains(q)
                || $0.tags.contains { $0.lowercased().contains(q) }
        }
    }

    /// The message shown when both the (routing-filtered) LoRA list and stack list are empty after search. When routed to ComfyUI, the
    /// actionable guidance is "no server LoRAs discovered yet — point Settings at a URL"; otherwise it's the ordinary local-library hint or
    /// "No matches" if entries exist but didn't match the search text.
    private var emptyStateMessage: LocalizedStringResource {
        if routedToComfyUI {
            return LocalizedStringResource(
                """
                No server LoRAs discovered for \(family.displayName). \
                Point Settings at a ComfyUI URL and it will catalog them automatically.
                """,
                comment: "LoRA picker, empty: ComfyUI routing found no LoRAs. The argument is the model family."
            )
        }
        if library.entries(for: family).isEmpty && library.stacks(for: family).isEmpty {
            return LocalizedStringResource(
                "No library LoRAs or stacks for \(family.displayName). Add them in \(SettingsPath.text(.loras)).",
                comment: "LoRA picker, empty: no LoRAs or stacks for this family. The argument is the model family."
            )
        }
        return LocalizedStringResource("No matches.", comment: "LoRA picker: the search matched nothing")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(family.displayName) LoRA Library").font(.headline)

            SearchField(
                String(localized: "Search name, trigger, or tag", comment: "LoRA picker search placeholder"), text: $search,
                onSubmit: { (selection ?? firstRow).map { choose($0) } },
                onMoveDown: {
                    selection = firstRow
                    listFocused = true
                }
            )

            if entries.isEmpty && stacks.isEmpty {
                Text(emptyStateMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 30)
            } else {
                PickerList(selection: $selection, isFocused: $listFocused, onChoose: choose, onDelete: removeIfAdded) { row in
                    switch row {
                    case let .entry(id):
                        if entries.contains(where: { $0.id == id && isAdded($0) }) {
                            Button("Remove") { choose(row) }
                        } else {
                            Button("Add") { choose(row) }
                        }
                    case let .stack(id):
                        Button("Apply Stack") { choose(row) }
                            .disabled(stacks.first { $0.id == id }.map { !missingMembers($0).isEmpty } ?? true)
                    }
                } content: {
                    if !stacks.isEmpty {
                        Section {
                            ForEach(stacks) { stack in stackRow(stack).tag(Row.stack(stack.id)) }
                        } header: {
                            sectionHeader("Stacks")
                        }
                    }
                    if !entries.isEmpty {
                        Section {
                            ForEach(entries) { entry in libraryRow(entry).tag(Row.entry(entry.id)) }
                        } header: {
                            sectionHeader("LoRAs")
                        }
                    }
                }
            }

            if onEditLibrary != nil || onSaveAsStack != nil {
                Spacer(minLength: 0)
                Divider()
                footer
            }
        }
        .padding()
        .frame(width: 460, height: 420)
    }

    /// Edit Library… and Save as Stack…, so curating needn't start in Settings.
    /// Both close the popover first: a sheet never opens from a popover.
    private var footer: some View {
        HStack {
            if let onEditLibrary {
                Button("Edit Library…", action: onEditLibrary)
            }
            Spacer()
            if let onSaveAsStack {
                Button("Save as Stack…", action: onSaveAsStack)
                    .disabled(addedPaths.isEmpty)
                    .help(addedPaths.isEmpty ? Text("Add LoRAs to the list first") : Text("Save the list's LoRAs and strengths as a stack"))
            }
        }
    }

    private var firstRow: Row? {
        stacks.first.map { .stack($0.id) } ?? entries.first.map { .entry($0.id) }
    }

    /// Return, a double-click or the context menu: what the row's own button does. A
    /// LoRA is added or removed; a stack is applied on top of the list, never undone.
    private func choose(_ row: Row) {
        switch row {
        case let .entry(id):
            if let entry = entries.first(where: { $0.id == id }) {
                toggle(entry)
            }
        case let .stack(id):
            if let stack = stacks.first(where: { $0.id == id }), missingMembers(stack).isEmpty {
                onApplyStack(stack)
            }
        }
    }

    /// The Delete key: Remove for a LoRA in the list; nothing for one that isn't, or a stack.
    private func removeIfAdded(_ row: Row) {
        if case let .entry(id) = row, let entry = entries.first(where: { $0.id == id }), isAdded(entry) {
            onRemoveLibrary(entry)
        }
    }

    private func isAdded(_ entry: LibraryLora) -> Bool {
        addedPaths.contains(entry.path)
    }

    private func toggle(_ entry: LibraryLora) {
        if isAdded(entry) {
            onRemoveLibrary(entry)
        } else {
            onAddLibrary(entry)
        }
    }

    private func sectionHeader(_ text: LocalizedStringResource) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private func missingMembers(_ stack: LoraStack) -> [LoraEntry] {
        library.missingMembers(of: stack, routedToComfyUI: routedToComfyUI)
    }

    private func libraryRow(_ entry: LibraryLora) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.displayName).font(.callout).lineLimit(1).truncationMode(.middle)
                    if entry.isServerLoRA {
                        NeutralChip("Server")
                    }
                }
                if !entry.triggerWords.isEmpty {
                    Text("Trigger: \(entry.triggerWords)")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isAdded(entry) {
                Button("Remove") { onRemoveLibrary(entry) }
            } else {
                Button("Add") { onAddLibrary(entry) }
            }
        }
        .padding(.vertical, 4)
    }

    private func stackRow(_ stack: LoraStack) -> some View {
        let missing = missingMembers(stack)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(stack.displayName).font(.callout).lineLimit(1)
                    NeutralChip("\(stack.loras.count)")
                }
                let names = stack.loras.map(\.displayName).joined(separator: ", ")
                if !names.isEmpty {
                    Text(names).font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                if !missing.isEmpty {
                    StatusLabel(
                        "Not on server: \(missing.map(\.displayName).joined(separator: ", "))",
                        role: .warning, font: .caption2
                    )
                    .lineLimit(2).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Apply") { onApplyStack(stack) }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(!missing.isEmpty)
                .help(
                    missing.isEmpty
                        ? Text(verbatim: "")
                        :
                        Text("Edit this stack in \(Self.stacksPath) to replace the missing LoRAs")
                )
        }
        .padding(.vertical, 4)
    }
}
