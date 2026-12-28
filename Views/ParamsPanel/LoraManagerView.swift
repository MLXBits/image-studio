import SwiftUI

struct LoraManagerView: View {
    @Binding var loras: [LoraEntry]
    var showNotes: Bool = false
    var alwaysExpanded: Bool = false
    var showAdd: Bool = true
    var defaultLoras: [LoraEntry] = []
    var modelFamily: ModelFamily = .flux
    /// When set, a library/stacks picker button appears in the header. Nil in
    /// contexts that only edit a raw list (e.g. Settings defaults).
    var library: LoraLibraryStore?
    /// Called with a library LoRA's trigger words when it (or a stack) is
    /// activated, so the host can insert them into the prompt.
    var onInsertTriggerWords: ((String) -> Void)?
    var onReset: (() -> Void)?
    /// The picker offers Edit Library… and Save as Stack…; off in Settings, where
    /// this view edits a stack and the library is a tab away.
    var editsLibrary: Bool = true
    @AppStorage("lorasSectionExpanded") private var isExpanded: Bool = false
    @State private var showingAdd: Bool = false
    @State private var showingPicker: Bool = false
    @State private var newPath: String = ""
    @State private var editingID: UUID?
    /// Save as Stack… was pressed: its sheet opens once the popover has closed.
    @State private var pendingSaveAsStack = false
    @State private var showingSaveAsStack = false
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 8) {
            header
            if alwaysExpanded || isExpanded {
                loraList
            }
        }
        .sheet(isPresented: $showingAdd) { addLoraSheet }
        .sheet(isPresented: $showingSaveAsStack) {
            if let library {
                SaveLoraStackSheet(loras: loras, family: modelFamily, library: library)
            }
        }
        // A sheet never opens from inside a popover: close it, then present from here (HIG-W4-05).
        .onChange(of: showingPicker) { _, showing in
            if !showing, pendingSaveAsStack {
                pendingSaveAsStack = false
                showingSaveAsStack = true
            }
        }
    }

    @ViewBuilder
    private var title: some View {
        Text("LoRAs")
            .font(.caption)
            .foregroundStyle(.secondary)
        if !loras.isEmpty {
            NeutralChip("\(loras.count)")
        }
        Spacer()
    }

    private var header: some View {
        HStack {
            // Reset and the buttons below are siblings of the disclosure button, so
            // they don't open or close the list.
            if alwaysExpanded {
                HStack(spacing: 4) { title }
            } else {
                DisclosureHeader(isExpanded: $isExpanded) { title }
            }
            if let onReset {
                Button("Reset", action: onReset)
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            if library != nil {
                Button { showingPicker = true } label: {
                    Image(systemName: "books.vertical")
                        .font(.caption)
                }
                .buttonStyle(.iconButton)
                .iconLabel("LoRA Library", help: "Add from library or apply a stack")
                // A popover, not a sheet: the list stays in view while you add
                // several, and Return in its search field doesn't close it (HIG-W4-05).
                .popover(isPresented: $showingPicker) { libraryPicker }
                .restoresFocus(afterPopover: showingPicker)
            }
            if showAdd {
                Button {
                    if !alwaysExpanded {
                        isExpanded = true
                    }; showingAdd = true
                } label: {
                    Image(systemName: "plus")
                        .font(.caption)
                }
                .buttonStyle(.iconButton)
                .iconLabel("Add LoRA")
            }
        }
    }

    /// Rows are editable (delete + reorder) whenever the list can be added to —
    /// either via the manual add button or the library/stacks picker. Prevents
    /// the "can add but can't remove" asymmetry in the Flux/Krea 2 panels, which
    /// hide manual add but still offer the library picker.
    private var rowsEditable: Bool {
        showAdd || library != nil
    }

    private var loraList: some View {
        VStack(spacing: 19) {
            ForEach(loras) { lora in
                let index = loras.firstIndex { $0.id == lora.id } ?? 0
                LoraRowView(
                    lora: $loras.element(lora),
                    name: name(for: lora),
                    showNotes: showNotes,
                    showDelete: rowsEditable,
                    canMoveUp: index > 0,
                    canMoveDown: index < loras.count - 1,
                    onMoveUp: { move(from: index, to: index - 1) },
                    onMoveDown: { move(from: index, to: index + 1) },
                    isLost: FileAccessPath.isLocal(lora.path) && !settings.fileAccess.canReach(lora.path),
                    isNotOnServer: settings.comfyBackendEnabled[modelFamily.id] == true
                        && library?.isMissingFromServer(lora, family: modelFamily) == true,
                    onLocate: { Task { await locate(lora.id) } },
                    onDelete: { remove(id: lora.id) }
                )
            }
        }
        .padding(.top, 4)
    }

    private var missingDefaults: [LoraEntry] {
        let current = Set(loras.map(\.path))
        return defaultLoras.filter { !current.contains($0.path) }
    }

    private var addLoraSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add LoRA").font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("\(Terms.huggingFace) repo ID or local path")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("org/repo or /path/to/lora.safetensors", text: $newPath)
                        .textFieldStyle(.roundedBorder)
                    Button("Browse…") { Task { await browseLocalFile() } }
                }
            }

            if !missingDefaults.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Missing from defaults")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(missingDefaults) { lora in
                        HStack {
                            Text(lora.displayName)
                                .font(.caption)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Restore") { loras.append(lora) }
                                .controlSize(.small)
                        }
                    }
                    Button("Restore All") { missingDefaults.forEach { loras.append($0) } }
                        .controlSize(.small)
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { showingAdd = false; newPath = "" }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { addLora() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(newPath.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding()
        .frame(width: 440)
    }

    // MARK: - Library & stacks picker

    @ViewBuilder
    private var libraryPicker: some View {
        if let library {
            LoraLibraryPicker(
                library: library,
                family: modelFamily,
                addedPaths: Set(loras.map(\.path)),
                onAddLibrary: { addFromLibrary($0) },
                onRemoveLibrary: { removeFromList($0) },
                onApplyStack: { applyStack($0) },
                onEditLibrary: editsLibrary ? { editLibrary() } : nil,
                onSaveAsStack: editsLibrary ? { saveAsStack() } : nil
            )
        }
    }

    /// Edit Library…: Settings ▸ LoRAs, on this family's library.
    private func editLibrary() {
        showingPicker = false
        SettingsDestination(tab: .loras, loraFamily: modelFamily).open(with: openSettings)
    }

    /// Save as Stack…: the name sheet follows once the popover has closed.
    private func saveAsStack() {
        pendingSaveAsStack = true
        showingPicker = false
    }

    /// Card title: the curated library name when the LoRA is cataloged,
    /// otherwise the entry's own filename/repo fallback.
    private func name(for lora: LoraEntry) -> String {
        library?.libraryEntry(path: lora.path)?.displayName ?? lora.displayName
    }

    private func addLora() {
        let trimmed = newPath.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        loras.append(LoraEntry(path: trimmed, modelFamily: modelFamily))
        newPath = ""
        showingAdd = false
    }

    /// Adds a library LoRA (deduped by path) and inserts its trigger words.
    private func addFromLibrary(_ lib: LibraryLora) {
        if !loras.contains(where: { $0.path == lib.path }) {
            loras.append(lib.toEntry())
        }
        if let onInsertTriggerWords, !lib.triggerWords.isEmpty {
            onInsertTriggerWords(lib.triggerWords)
        }
    }

    /// The picker's Remove: takes a library LoRA out of the list, matched by path as
    /// adding dedupes. Its trigger words stay in the prompt, which may have been edited since.
    private func removeFromList(_ lib: LibraryLora) {
        loras.removeAll { $0.path == lib.path }
    }

    /// Merges a stack into the current list — adds missing entries by path,
    /// updates strength/enabled on existing ones — then inserts every member's
    /// trigger words (looked up in the library by path).
    private func applyStack(_ stack: LoraStack) {
        for entry in stack.loras {
            if let idx = loras.firstIndex(where: { $0.path == entry.path }) {
                loras[idx].strength = entry.strength
                loras[idx].enabled = entry.enabled
            } else {
                loras.append(entry)
            }
        }
        guard let onInsertTriggerWords, let library else { return }
        let triggers = stack.loras
            .compactMap { library.libraryEntry(path: $0.path)?.triggerWords }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        if !triggers.isEmpty {
            onInsertTriggerWords(triggers)
        }
    }

    private func browseLocalFile() async {
        if let path = await GrantingPanel.chooseFile(
            title: "Select LoRA", message: "Choose a .safetensors LoRA file", allowedContentTypes: [.safetensors],
            access: settings.fileAccess
        ) {
            newPath = path
        }
    }

    private func remove(id: UUID) {
        loras.removeAll { $0.id == id }
    }

    /// Points this generation's LoRA at the file again, and its library entry with it.
    private func locate(_ id: UUID) async {
        guard let lora = loras.first(where: { $0.id == id }) else { return }
        let old = URL(fileURLWithPath: lora.path)
        guard let path = await GrantingPanel.chooseFile(
            title: "Locate LoRA", message: "Choose \(old.lastPathComponent) again.",
            startingAt: old.deletingLastPathComponent(), allowedContentTypes: [.safetensors],
            access: settings.fileAccess
        ) else { return }
        if let entry = library?.libraryEntry(path: old.path) {
            library?.relocate(entry.id, to: path)
        }
        // The list may have changed while the panel was up.
        if let index = loras.firstIndex(where: { $0.id == id }) {
            loras[index].path = path
        }
    }

    private func move(from: Int, to: Int) {
        guard to >= 0, to < loras.count else { return }
        loras.swapAt(from, to)
    }
}

/// Save as Stack…: names the panel's LoRAs as a new stack for its family, with
/// their strengths and on/off states (HIG-W9-02). Tags and edits stay in
/// Settings ▸ LoRAs ▸ Stacks.
private struct SaveLoraStackSheet: View {
    let loras: [LoraEntry]
    let family: ModelFamily
    let library: LoraLibraryStore

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Save as Stack").font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                TextField("Stack name", text: $name, prompt: Text("e.g. Film portrait"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
                Text("\(loras.count) LoRAs for \(family.displayName), at their current strengths.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
            }
        }
        .padding()
        .frame(width: 360)
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        // Members keep this family's tag so the runner routes them correctly.
        let members = loras.map { var e = $0; e.modelFamily = family; return e }
        library.upsert(LoraStack(name: trimmedName, modelFamily: family, loras: members))
        dismiss()
    }
}
