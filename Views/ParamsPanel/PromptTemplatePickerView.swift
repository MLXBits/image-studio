import SwiftUI

/// Picks style templates. A transient popover: a click outside or Esc closes it,
/// and every pick applies at once.
struct PromptTemplatePickerView: View {
    /// The main window's: this view shows in a popover, whose own undo manager
    /// goes away when it closes.
    let undoManager: UndoManager?
    /// Asks for the New (nil) or Edit Template sheet. The host closes this
    /// popover first, then presents it: a sheet never stands on a popover (HIG-W4-04).
    let onEdit: (PromptTemplate?) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    /// The popover opens with focus on the list, not on its first control: the +
    /// button would take the focus ring, and Space would open a new template.
    @FocusState private var listFocused: Bool
    /// The row ↑/↓ and Return act on.
    @State private var selection: PromptTemplate.ID?

    var body: some View {
        VStack(spacing: 0) {
            pickerHeader
            Divider()
            templateList
        }
        .frame(width: 360)
        .task { listFocused = true }
        .onExitCommand { dismiss() }
        .undoShortcuts(undoManager)
    }

    // MARK: - Header

    private var pickerHeader: some View {
        HStack {
            Text("Style Templates")
                .font(.headline)
            Spacer()
            if !settings.activeTemplateIDs.isEmpty {
                Button("Clear") { settings.activeTemplateIDs = [] }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            Button { onEdit(nil) } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.iconButton)
            .iconLabel("Add Custom Template")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Template list

    private var templateList: some View {
        PickerList(
            selection: $selection, isFocused: $listFocused,
            onChoose: toggle, onDelete: deleteIfCustom, onSpace: toggle
        ) { id in
            // The LoRA picker's words for the same toggle.
            Button(settings.activeTemplateIDs.contains(id) ? "Remove" : "Add") { settings.toggleTemplate(id) }
            if let template = settings.customTemplates.first(where: { $0.id == id }) {
                Divider()
                Button("Edit…") { onEdit(template) }
                Button("Delete") { deleteCustomTemplate(id: id) }
            }
        } content: {
            if !settings.customTemplates.isEmpty {
                templateSection(
                    category: .custom,
                    // A to Z, not creation order. Storage keeps its order, so undoing a delete
                    // reinserts at the index it left.
                    templates: settings.customTemplates.sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    },
                    allowsEdit: true
                )
            }
            ForEach(TemplateCategory.allCases.filter { $0 != .custom }, id: \.rawValue) { category in
                let templates = BuiltInTemplates.all.filter { $0.category == category }
                if !templates.isEmpty {
                    templateSection(category: category, templates: templates, allowsEdit: false)
                }
            }
        }
        // A list has no height of its own in a popover.
        .frame(height: 520)
    }

    private func toggle(_ id: PromptTemplate.ID) {
        settings.toggleTemplate(id)
    }

    /// The Delete key: only a custom template can go.
    private func deleteIfCustom(_ id: PromptTemplate.ID) {
        if settings.customTemplates.contains(where: { $0.id == id }) {
            deleteCustomTemplate(id: id)
            selection = nil
        }
    }

    private func templateSection(
        category: TemplateCategory,
        templates: [PromptTemplate],
        allowsEdit: Bool
    ) -> some View {
        Section {
            ForEach(templates) { template in
                templateRow(template, allowsEdit: allowsEdit)
                    .tag(template.id)
                    .listRowInsets(EdgeInsets())
            }
        } header: {
            Text(category.displayName.uppercased())
                .font(.caption2)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Opaque: nothing under a popover's list is an image.
                .background(.background)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private func templateRow(_ template: PromptTemplate, allowsEdit: Bool) -> some View {
        let isActive = settings.activeTemplateIDs.contains(template.id)
        // A button, so the keyboard reaches it and VoiceOver can press it. The edit
        // buttons sit beside it, not inside its label, so each stays its own control.
        HStack(alignment: .top, spacing: 4) {
            Button {
                settings.toggleTemplate(template.id)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    thumbnailView(for: template)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(template.name)
                            .font(.callout)
                            .fontWeight(.medium)
                        if !template.useCases.isEmpty {
                            Text(template.useCases)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilitySelected(isActive)

            // The checkmark ends every row, after any edit buttons, so the column
            // lines up across sections. Centred on the name line.
            HStack(spacing: 4) {
                if allowsEdit {
                    editButtons(for: template)
                }
                Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isActive ? ColorRole.accent : Color.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: IconButtonMetrics.compact)
            .padding(.top, 5)
        }
        .padding(.trailing, 12)
        // A click anywhere else in the row toggles it too, as before; the edit
        // buttons take their own clicks.
        .contentShape(Rectangle())
        .onTapGesture { settings.toggleTemplate(template.id) }
    }

    private func thumbnailView(for template: PromptTemplate) -> some View {
        Group {
            if let name = template.exampleImageName {
                if template.isBuiltIn {
                    // Asset catalog — use SwiftUI Image directly (NSImage(named:) is unreliable for xcassets)
                    Image(name)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFill()
                } else if FileManager.default.fileExists(atPath: name),
                          let img = NSImage(contentsOfFile: name) {
                    // Custom template — file path on disk
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholderIcon(for: template.category)
                }
            } else {
                placeholderIcon(for: template.category)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: Radius.nestedMinimum))
    }

    private func placeholderIcon(for category: TemplateCategory) -> some View {
        Image(systemName: categorySymbol(for: category))
            .font(.title2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.fill.quaternary)
    }

    private func editButtons(for template: PromptTemplate) -> some View {
        HStack(spacing: 2) {
            Button {
                onEdit(template)
            } label: {
                Image(systemName: "pencil")
                    .font(.caption)
            }
            .buttonStyle(.iconButtonCompact)
            .foregroundStyle(.secondary)
            .iconLabel("Edit \(template.name)", help: "Edit template")

            Button {
                deleteCustomTemplate(id: template.id)
            } label: {
                Image(systemName: Symbol.delete)
                    .font(.caption)
            }
            .buttonStyle(.iconButtonCompact)
            .foregroundStyle(.secondary)
            .iconLabel("Delete \(template.name)", help: "Delete template")
        }
    }

    /// Deletes a custom template; Edit ▸ Undo puts it back, still selected if it was.
    private func deleteCustomTemplate(id: UUID) {
        let settings = settings
        let taken = ListUndo.Taken<PromptTemplate>()
        var activeIndex: Int?
        // Records what it removes each time, so Undo after a Redo puts back the
        // template as it was then.
        let delete = {
            taken.entries = ListUndo.removed(from: settings.customTemplates) { $0.id == id }
            activeIndex = settings.activeTemplateIDs.firstIndex(of: id)
            settings.customTemplates.removeAll { $0.id == id }
            settings.activeTemplateIDs.removeAll { $0 == id }
        }
        delete()
        UndoRegistration.register(
            undoManager, name: String(localized: "Delete Template", comment: "Undo action name: a style template"),
            undo: {
                settings.customTemplates = ListUndo.reinserting(taken.entries, into: settings.customTemplates)
                if let activeIndex, !settings.activeTemplateIDs.contains(id) {
                    settings.activeTemplateIDs.insert(id, at: min(activeIndex, settings.activeTemplateIDs.count))
                }
            },
            redo: delete
        )
    }

    private func categorySymbol(for category: TemplateCategory) -> String {
        switch category {
        case .lighting: "sun.max"
        case .camera: "camera"
        case .detail: "sparkles"
        case .shotType: "viewfinder"
        case .custom: "person.crop.square"
        }
    }
}

// MARK: - Add / Edit Sheet

/// The New or Edit Template sheet's subject, from the picker's + or pencil.
struct TemplateEditRequest: Identifiable {
    let id = UUID()
    /// Nil for a new template.
    let template: PromptTemplate?
}

struct TemplateEditSheet: View {
    let template: PromptTemplate?
    /// The active library, where the example-image picker opens.
    let libraryPath: String
    let onSave: (PromptTemplate) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var positiveTemplate: String
    @State private var negativeTemplate: String
    @State private var useCases: String
    @State private var exampleImagePath: String
    @State private var imageError: AppAlert?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(template == nil ? "New Template" : "Edit Template")
                .font(.headline)

            nameField
            useCasesField
            positiveField
            negativeField
            imageField

            Divider()

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(template == nil ? "Add" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                        || positiveTemplate.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .errorAlert($imageError)
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Name")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("e.g. Moody Portrait", text: $name)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var useCasesField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Use Cases")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("— one line, shown as a hint in the picker")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            TextField("e.g. Headshots, editorial, social media", text: $useCases)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var positiveField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Positive Template")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("— use {prompt} as placeholder for your text")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $positiveTemplate)
                .font(.body)
                .frame(minHeight: 60)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: Radius.nestedMinimum))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.nestedMinimum)
                        .strokeBorder(.separator, lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if positiveTemplate.isEmpty {
                        Text("{prompt}, your style additions here…")
                            .foregroundStyle(.tertiary)
                            .font(.body)
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var negativeField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Negative Template")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("— optional, only used by models that support negative prompts")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $negativeTemplate)
                .font(.body)
                .frame(minHeight: 44)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: Radius.nestedMinimum))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.nestedMinimum)
                        .strokeBorder(.separator, lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if negativeTemplate.isEmpty {
                        Text("Things to avoid (optional)…")
                            .foregroundStyle(.tertiary)
                            .font(.body)
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var imageField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Example Image")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if !exampleImagePath.isEmpty,
                   FileManager.default.fileExists(atPath: exampleImagePath),
                   let img = NSImage(contentsOfFile: exampleImagePath) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.nestedMinimum))
                    Button {
                        exampleImagePath = ""
                    } label: {
                        Image(systemName: Symbol.clear)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.iconButton)
                    .iconLabel("Remove Example Image")
                }
                Button("Choose Image…") { Task { await browseExampleImage() } }
                    .controlSize(.small)
            }
        }
    }

    init(template: PromptTemplate?, libraryPath: String, onSave: @escaping (PromptTemplate) -> Void) {
        self.template = template
        self.libraryPath = libraryPath
        self.onSave = onSave
        _name = State(initialValue: template?.name ?? "")
        _positiveTemplate = State(initialValue: template?.positiveTemplate ?? "")
        _negativeTemplate = State(initialValue: template?.negativeTemplate ?? "")
        _useCases = State(initialValue: template?.useCases ?? "")
        _exampleImagePath = State(initialValue: template?.exampleImageName ?? "")
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return }
        let saved = PromptTemplate(
            id: template?.id ?? UUID(),
            name: trimmedName,
            positiveTemplate: positiveTemplate.trimmingCharacters(in: .whitespacesAndNewlines),
            negativeTemplate: negativeTemplate.trimmingCharacters(in: .whitespacesAndNewlines),
            category: .custom,
            isBuiltIn: false,
            useCases: useCases.trimmingCharacters(in: .whitespaces),
            exampleImageName: exampleImagePath.isEmpty ? nil : exampleImagePath
        )
        onSave(saved)
        dismiss()
    }

    private func browseExampleImage() async {
        let urls = await SourceImagePanel.choose(
            message: String(localized: "Choose an image that shows this style.", comment: "Open panel message: template example image"),
            prompt: String(localized: "Choose", comment: "Open panel button"),
            library: libraryPath
        )
        guard let url = urls.first else { return }
        do {
            if let usable = try SourceImageFormat.usablePath(for: url.path, tempPrefix: "template-example") {
                exampleImagePath = settings.adoptSourceImage(usable)
            } else {
                imageError = ImagePasteboard.unreadable()
            }
        } catch {
            imageError = ImagePasteboard.addFailed(error)
        }
    }
}
