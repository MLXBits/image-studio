import SwiftUI

// MARK: - Library editor

/// Manages the curated ``LibraryLora`` entries for a single model family.
///
/// The library is the single catalog of LoRAs, and ``LibraryLora/isDefault``
/// is the single source of the "default LoRAs" auto-applied to new
/// generations. A saved combo is a ``LoraStack``, built from these same
/// entries.
struct LoraLibraryEditorView: View {
    let family: ModelFamily
    @Environment(LoraLibraryStore.self) private var libraryStore
    @Environment(AppSettings.self) private var settings
    @State private var editing: LibraryLora?
    @State private var deleting: LibraryLora?
    @State private var selected: Set<LibraryLora.ID> = []
    @AppStorage("loraLibrarySort") private var sortOrder: LoraLibrarySort = .added

    /// True when this family routes generation to a ComfyUI server; used only for the empty-state message so it can point at discovery
    /// rather than local file-adding.
    private var routedToComfyUI: Bool {
        settings.comfyBackendEnabled[family.id] == true
    }

    private var emptyStateMessage: String {
        if routedToComfyUI {
            return "No server LoRAs discovered for \(family.displayName) yet. Point Settings at a ComfyUI URL and"
                + " it will catalog them automatically."
        }
        return "No library LoRAs for \(family.displayName) yet."
    }

    private var entries: [LibraryLora] {
        // From the store's own order, the order they were added in: `entries(for:)` sorts by name.
        LoraLibrarySort.sorted(libraryStore.library.filter { $0.modelFamily == family }, by: sortOrder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(
                    "Your catalog of \(family.displayName) LoRAs. Switch one on to auto-apply it "
                        + "to every new generation; add any to a job or Stack from the LoRA picker."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                Picker("Sort", selection: $sortOrder) {
                    ForEach(LoraLibrarySort.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .fixedSize()
                .controlSize(.small)
                Button {
                    editing = LibraryLora(modelFamily: family)
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .controlSize(.small)
            }

            if entries.isEmpty {
                Text(emptyStateMessage)
            } else {
                SettingsEditableList(
                    items: entries, selection: $selected, onEdit: { editing = $0 },
                    onDelete: { entry in isRemovable(entry) ? { deleting = entry } : nil },
                    menu: { menu(for: $0) },
                    row: { row($0) }
                )
            }
        }
        .sheet(item: $editing) { entry in
            LibraryLoraEditSheet(draft: entry, family: family)
                .environment(libraryStore)
                .environment(settings)
        }
        .confirmationDialog(
            "Remove “\(deleting?.displayName ?? "")” from the library?",
            isPresented: $deleting.isPresent(), titleVisibility: .visible, presenting: deleting
        ) { entry in
            Button("Remove", role: .destructive) { libraryStore.deleteLibrary(id: entry.id) }
        } message: { _ in Text("Saved stacks drop it, unless another library entry uses the same file. The file on disk is not deleted.") }
    }

    private func row(_ entry: LibraryLora) -> some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { entry.isDefault },
                set: { on in
                    var updated = entry
                    updated.isDefault = on
                    libraryStore.upsert(updated)
                }
            )) {
                Text("Default") // VoiceOver label; the tooltip explains it to sighted users
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("Auto-apply to every new \(family.displayName) generation")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if entry.isServerLoRA {
                        let gone = libraryStore.isGoneFromServer(entry, configuredURL: settings.comfyURL)
                        Text(gone ? "Not on server" : "Server")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background((gone ? Color.orange : .blue).opacity(0.2), in: Capsule())
                            .foregroundStyle(gone ? .orange : .blue)
                    }
                    RatingChip(rating: entry.rating)
                    TagChips(tags: entry.tags)
                }
                if !entry.triggerWords.isEmpty {
                    Text("Trigger: \(entry.triggerWords)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if isLost(entry) {
                    HStack(spacing: 6) {
                        Label("Access lost", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        Button("Locate…") { Task { await locate(entry) } }
                            .buttonStyle(.link)
                            .font(.caption2)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit") { editing = entry }
                .controlSize(.small)
            // Hidden, not omitted, so Edit stays aligned.
            let removable = isRemovable(entry)
            Button { deleting = entry } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                .buttonStyle(.iconButtonCompact)
                .iconLabel("Remove \(entry.displayName)")
                .opacity(removable ? 1 : 0)
                .disabled(!removable)
                .accessibilityHidden(!removable)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func menu(for entry: LibraryLora) -> some View {
        Button("Edit…") { editing = entry }
        Toggle("Use by Default", isOn: Binding(
            get: { entry.isDefault },
            set: { on in
                var updated = entry
                updated.isDefault = on
                libraryStore.upsert(updated)
            }
        ))
        if isLost(entry) {
            Button("Locate…") { Task { await locate(entry) } }
        }
        if isRemovable(entry) {
            Divider()
            Button("Remove…") { deleting = entry }
        }
    }

    /// A server LoRA is removable only once the server no longer lists it: removing one that is still
    /// there leaves the file alone and rediscovery re-adds it.
    private func isRemovable(_ entry: LibraryLora) -> Bool {
        !entry.isServerLoRA || libraryStore.isGoneFromServer(entry, configuredURL: settings.comfyURL)
    }

    /// A local LoRA file the app can't open any more: deleted, moved, or (App
    /// Store build) its grant gone. Never true in the DMG, or for server LoRAs.
    private func isLost(_ entry: LibraryLora) -> Bool {
        !entry.isServerLoRA && FileAccessPath.isLocal(entry.path) && !settings.fileAccess.canReach(entry.path)
    }

    private func locate(_ entry: LibraryLora) async {
        let old = URL(fileURLWithPath: entry.path)
        if let path = await GrantingPanel.chooseFile(
            title: "Locate LoRA", message: "Choose \(old.lastPathComponent) again.",
            startingAt: old.deletingLastPathComponent(), allowedContentTypes: [.safetensors],
            access: settings.fileAccess
        ) {
            libraryStore.relocate(entry.id, to: path)
        }
    }
}

private struct LibraryLoraEditSheet: View {
    @State private var draft: LibraryLora
    let family: ModelFamily
    @Environment(LoraLibraryStore.self) private var libraryStore
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var tagsText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.name.isEmpty && draft.path.isEmpty ? "Add Library LoRA" : "Edit Library LoRA")
                .font(.headline)

            field("Name") {
                TextField("Optional — defaults to file name", text: $draft.name)
                    .textFieldStyle(.roundedBorder)
            }

            field("HuggingFace repo ID or local path") {
                HStack {
                    TextField("org/repo or /path/to/lora.safetensors", text: $draft.path)
                        .textFieldStyle(.roundedBorder)
                    Button("Browse…") { Task { await browse() } }
                }
            }

            field("Trigger words (auto-inserted into the prompt)") {
                TextField("e.g. neon glow, cyberpunk", text: $draft.triggerWords)
                    .textFieldStyle(.roundedBorder)
            }

            field("Default strength") {
                HStack(spacing: 6) {
                    Slider(value: $draft.defaultStrength, in: -1 ... 2)
                        .accessibilityLabel("Default strength")
                    TextField("Default strength", value: $draft.defaultStrength, format: .number.precision(.fractionLength(2)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 52)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Toggle("Default LoRA — auto-apply to every new \(family.displayName) generation", isOn: $draft.isDefault)
                .toggleStyle(.checkbox)
                .font(.caption)

            HStack(alignment: .top, spacing: 12) {
                field("Tags (comma-separated)") {
                    TextField("portrait, film", text: $tagsText)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Rating").font(.caption).foregroundStyle(.secondary)
                    Picker("Rating", selection: $draft.rating) {
                        ForEach(LoraRating.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }
            }

            field("Notes") {
                TextField("Recommended strength, source…", text: $draft.notes)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.isValid)
            }
        }
        .padding()
        .frame(width: 460)
    }

    init(draft: LibraryLora, family: ModelFamily) {
        _draft = State(initialValue: draft)
        self.family = family
        _tagsText = State(initialValue: draft.tags.joined(separator: ", "))
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func save() {
        draft.modelFamily = family
        draft.tags = parseTags(tagsText)
        libraryStore.upsert(draft)
        dismiss()
    }

    private func browse() async {
        if let path = await GrantingPanel.chooseFile(
            title: "Select LoRA", message: "Choose a .safetensors LoRA file", allowedContentTypes: [.safetensors],
            access: settings.fileAccess
        ) {
            draft.path = path
        }
    }
}

// MARK: - Stacks editor

/// Manages saved ``LoraStack`` combos for a single model family.
struct LoraStacksEditorView: View {
    let family: ModelFamily
    @Environment(LoraLibraryStore.self) private var libraryStore
    @Environment(AppSettings.self) private var settings
    @State private var editing: LoraStack?
    @State private var deleting: LoraStack?
    @State private var selected: Set<LoraStack.ID> = []

    private var stacks: [LoraStack] {
        libraryStore.stacks(for: family)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Named LoRA combinations. Apply a whole stack to a job in one click from the LoRA picker.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("Empty stack") { editing = LoraStack(modelFamily: family) }
                    let defaults = libraryStore.defaultLoras(for: family)
                    Button("From current default LoRAs") {
                        editing = LoraStack(modelFamily: family, loras: defaults)
                    }
                    .disabled(defaults.isEmpty)
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)
            }

            if stacks.isEmpty {
                Text("No saved stacks for \(family.displayName) yet.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                SettingsEditableList(
                    items: stacks, selection: $selected, onEdit: { editing = $0 },
                    onDelete: { stack in { deleting = stack } },
                    menu: { stack in
                        Button("Edit…") { editing = stack }
                        Divider()
                        Button("Delete…") { deleting = stack }
                    },
                    row: { row($0) }
                )
            }
        }
        .sheet(item: $editing) { stack in
            LoraStackEditSheet(draft: stack, family: family)
                .environment(libraryStore)
        }
        .confirmationDialog(
            "Delete the stack “\(deleting?.displayName ?? "")”?",
            isPresented: $deleting.isPresent(), titleVisibility: .visible, presenting: deleting
        ) { stack in
            Button("Delete", role: .destructive) { libraryStore.deleteStack(id: stack.id) }
        } message: { _ in Text("Its LoRAs stay in the library.") }
    }

    private func row(_ stack: LoraStack) -> some View {
        let missing = libraryStore.missingMembers(
            of: stack, routedToComfyUI: settings.comfyBackendEnabled[family.id] == true
        )
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if !missing.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help("Not on server: \(missing.map(\.displayName).joined(separator: ", "))")
                    }
                    Text(stack.displayName)
                        .font(.callout)
                        .lineLimit(1)
                    Text("\(stack.loras.count)")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.blue.opacity(0.2), in: Capsule())
                    RatingChip(rating: stack.rating)
                    TagChips(tags: stack.tags)
                }
                let names = stack.loras.map(\.displayName).joined(separator: ", ")
                if !names.isEmpty {
                    Text(names)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit") { editing = stack }
                .controlSize(.small)
            Button {
                deleting = stack
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            }
            .buttonStyle(.iconButtonCompact)
            .iconLabel("Remove \(stack.displayName)")
        }
        .padding(.vertical, 4)
    }
}

private struct LoraStackEditSheet: View {
    @State private var draft: LoraStack
    let family: ModelFamily
    @Environment(LoraLibraryStore.self) private var libraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var tagsText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.name.isEmpty ? "New Stack" : "Edit Stack")
                .font(.headline)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Name").font(.caption).foregroundStyle(.secondary)
                    TextField("Stack name", text: $draft.name)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Rating").font(.caption).foregroundStyle(.secondary)
                    Picker("Rating", selection: $draft.rating) {
                        ForEach(LoraRating.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Tags (comma-separated)").font(.caption).foregroundStyle(.secondary)
                TextField("portrait, film", text: $tagsText)
                    .textFieldStyle(.roundedBorder)
            }

            Divider()

            ScrollView {
                LoraManagerView(
                    loras: $draft.loras,
                    showNotes: false,
                    alwaysExpanded: true,
                    modelFamily: family,
                    library: libraryStore
                )
                // Reserve the overlay scrollbar's gutter so it doesn't sit on
                // top of the strength fields / delete buttons at the right edge.
                .padding(.trailing, 14)
            }
            .frame(minHeight: 160, maxHeight: 260)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || draft.loras.isEmpty)
            }
        }
        .padding()
        .frame(width: 480)
    }

    init(draft: LoraStack, family: ModelFamily) {
        _draft = State(initialValue: draft)
        self.family = family
        _tagsText = State(initialValue: draft.tags.joined(separator: ", "))
    }

    private func save() {
        draft.modelFamily = family
        draft.tags = parseTags(tagsText)
        // Keep member entries tagged to this family so the runner routes them correctly.
        draft.loras = draft.loras.map { var e = $0; e.modelFamily = family; return e }
        libraryStore.upsert(draft)
        dismiss()
    }
}
