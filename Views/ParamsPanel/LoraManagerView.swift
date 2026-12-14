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
    @AppStorage("lorasSectionExpanded") private var isExpanded: Bool = false
    @State private var showingAdd: Bool = false
    @State private var showingPicker: Bool = false
    @State private var newPath: String = ""
    @State private var editingID: UUID?
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if alwaysExpanded {
            VStack(spacing: 8) {
                header
                loraList
            }
            .sheet(isPresented: $showingAdd) { addLoraSheet }
        } else {
            DisclosureGroup(isExpanded: $isExpanded) {
                loraList
            } label: {
                header
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(reduceMotion ? nil : .default) { isExpanded.toggle() } }
            }
            .sheet(isPresented: $showingAdd) { addLoraSheet }
        }
    }

    private var header: some View {
        HStack {
            Text("LoRAs")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !loras.isEmpty {
                Text("\(loras.count)")
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.blue.opacity(0.2), in: Capsule())
            }
            Spacer()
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
                Text("HuggingFace repo ID or local path")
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
                onApplyStack: { applyStack($0) }
            )
        }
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
