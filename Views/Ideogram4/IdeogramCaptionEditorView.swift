import AppKit
import SwiftUI

/// Full caption editing view: high-level desc, style, bbox canvas, element list, generate button.
struct IdeogramCaptionEditorView: View {
    @Binding var caption: IdeogramCaption
    @Binding var usePlainPrompt: Bool
    @Binding var plainPrompt: String
    let outputWidth: Int
    let outputHeight: Int

    @Environment(AppSettings.self) private var settings
    @Environment(ModelDownloadStore.self) private var downloads
    @Environment(\.undoManager) private var undoManager
    @State private var isGenerating: Bool = false
    @State private var generateError: String?
    @State private var generatorTask: Task<Void, Never>?
    @State private var lastGemmaLog: String = ""
    @State private var showGemmaLog: Bool = false
    @State private var jsonPasteError: AppAlert?
    @State private var autosaveTask: Task<Void, Never>?
    @State private var confirmingReset = false

    @AppStorage("ideogram.caption.styleExpanded") private var styleExpanded = true
    @AppStorage("ideogram.caption.bboxElementsExpanded") private var elementsExpanded = true

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Mode toggle + Reset
            HStack {
                Toggle(isOn: $usePlainPrompt) {
                    Text("Plain text mode")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Spacer()

                // No primaryAction: a split-button main click would run Copy and
                // clobber the system clipboard, so pasting external JSON would paste
                // the app's own caption back. Opening the menu must not copy.
                Menu {
                    Button("Copy") { copyJSON() }
                    Button("Paste") { pasteJSON() }
                } label: {
                    Text("JSON")
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Copies the Ideogram4-compliant JSON to the clipboard or pastes it in. "
                    + "Pasted JSON is validated before replacing the form values.")

                Button("Reset") { confirmingReset = true }
                    .buttonStyle(.plain)
                    .controlSize(.small)
                    .foregroundStyle(.red)
                    .help("Resets the entire form below, use to start over from scratch")
                    .confirmationDialog("Reset the caption?", isPresented: $confirmingReset, titleVisibility: .visible) {
                        Button("Reset", role: .destructive) { resetCaption() }
                    } message: {
                        Text("Clears the description, style, background, boxes, and plain prompt.")
                    }
            }
            .padding(.bottom, 8)
            .errorAlert($jsonPasteError)

            if usePlainPrompt {
                plainTextEditor
            } else {
                structuredEditor
            }
        }
        // The persistent store is otherwise only written at generate time, so
        // debounce-save the prompt state on edit too — edits (bbox moves, text,
        // colour palettes) then survive an app quit even without generating.
        .onChange(of: caption) { _, _ in scheduleAutosave() }
        .onChange(of: plainPrompt) { _, _ in scheduleAutosave() }
        .onChange(of: usePlainPrompt) { _, _ in scheduleAutosave() }
        .onDisappear {
            autosaveTask?.cancel()
            // A caption generation still running would write into an editor that is gone.
            generatorTask?.cancel()
            persistPromptState()
        }
    }

    // MARK: - Subviews (instance_property)

    private var plainTextEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Prompt")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
            GrowingPromptField(
                text: $plainPrompt,
                placeholder: "Describe your image…",
                label: "Prompt",
                hint: "Describe the image you want to generate"
            )
        }
    }

    private var structuredEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            generateSection

            SectionCard(title: "Description") {
                GrowingPromptField(
                    text: $caption.highLevelDescription,
                    placeholder: "Describe your image…",
                    label: "Description",
                    hint: "High-level description of the image you want to generate"
                )
            }

            SectionCard(title: "Background") {
                GrowingPromptField(
                    text: $caption.compositionalDeconstruction.background,
                    placeholder: "background description…",
                    label: "Background",
                    hint: "Background description of the image",
                    minHeight: 22
                )
            }

            CollapsibleSectionCard(
                title: "Style",
                isExpanded: $styleExpanded,
                trailing: {
                    if styleIsEmpty {
                        Text("not set")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                },
                content: { styleFields.padding(.leading, 4) }
            )

            elementsSection
        }
    }

    /// Parent "Elements" card: the BBox canvas editor plus the collapsible
    /// per-element list, each visually nested inside the Elements border.
    private var elementsSection: some View {
        SectionCard(title: "BBox Editor") {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    BBoxEditorView(
                        elements: $caption.compositionalDeconstruction.elements,
                        outputWidth: outputWidth,
                        outputHeight: outputHeight,
                        cameraStyle: $caption.styleDescription
                    )
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                }

                if !caption.compositionalDeconstruction.elements.isEmpty {
                    CollapsibleSectionCard(
                        title: "BBox Elements",
                        isExpanded: $elementsExpanded,
                        trailing: {
                            Text("\(caption.compositionalDeconstruction.elements.count) elements")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        },
                        content: { elementList }
                    )
                }
            }
        }
    }

    private var styleIsEmpty: Bool {
        caption.styleDescription?.isEmpty ?? true
    }

    private var styleFields: some View {
        let isPhoto = caption.styleDescription?.isPhotoMode ?? false
        return VStack(spacing: 6) {
            Picker("Style Kind", selection: Binding<Bool>(
                get: { caption.styleDescription?.isPhotoMode ?? false },
                set: { $0 ? enterPhotoMode() : enterArtStyleMode() }
            )) {
                Text("Photo").tag(true)
                Text("Art Style").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Photo: uses camera/lens field. Art Style: uses style description field. These are mutually exclusive.")

            styleTextField("Aesthetics", keyPath: \.aesthetics)
            styleTextField("Lighting", keyPath: \.lighting)

            if isPhoto {
                // Photo key order: aesthetics → lighting → photo → medium → color_palette
                cameraLensField
                styleTextField("Medium", keyPath: \.medium)
            } else {
                // Art key order: aesthetics → lighting → medium → art_style → color_palette
                styleTextField("Medium", keyPath: \.medium)
                styleTextField("Art Style", keyPath: \.artStyle)
            }
            colorPaletteField
        }
    }

    /// Camera/lens field — never sets `photo` to nil so `isPhotoMode` stays true while editing.
    private var cameraLensField: some View {
        let binding = Binding<String>(
            get: { caption.styleDescription?.photo ?? "" },
            set: { value in
                if caption.styleDescription == nil {
                    caption.styleDescription = IdeogramCaptionStyle()
                }
                caption.styleDescription?.photo = value
            }
        )
        return styleFieldRow("Camera / Lens", placeholder: "camera / lens…", text: binding)
    }

    /// Hex color palette backed by `[String]?`, edited as inline swatch chips.
    private var colorPaletteField: some View {
        let binding = Binding<[String]>(
            get: { caption.styleDescription?.colorPalette ?? [] },
            set: { values in
                if caption.styleDescription == nil {
                    caption.styleDescription = IdeogramCaptionStyle()
                }
                caption.styleDescription?.colorPalette = values.isEmpty ? nil : values
            }
        )
        // Label on its own row so the chip grid gets the full column width to wrap
        // into — in a label|field HStack it was boxed into one narrow column.
        return VStack(alignment: .leading, spacing: 6) {
            Text("Color Palette")
                .font(.caption)
                .foregroundStyle(.secondary)
            ColorPaletteEditor(colors: binding)
        }
    }

    private var elementList: some View {
        VStack(spacing: 6) {
            ForEach(caption.compositionalDeconstruction.elements) { el in
                IdeogramElementCard(element: $caption.compositionalDeconstruction.elements.element(el)) {
                    caption.compositionalDeconstruction.elements.removeAll { $0.id == el.id }
                }
            }
        }
    }

    private var generateSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Spacer()
            ModelDownloadStatusRow(model: settings.gemmaModel)
            if !isGenerating {
                ModelFirstUseNote(model: settings.gemmaModel)
            }
            HStack {
                Spacer()
                Button {
                    startGenerate()
                } label: {
                    HStack(spacing: 6) {
                        if isGenerating {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text(isGenerating
                            ? (downloads.active[settings.gemmaModel] != nil ? "Downloading model…" : "Generating…")
                            : "Generate with Gemma")
                    }
                }
                .disabled(
                    isGenerating
                        || caption.highLevelDescription.trimmingCharacters(in: .whitespaces).isEmpty
                )
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                InfoButton(
                    title: "Generate with Gemma",
                    description: "Runs Gemma on the Description field below and fills in "
                        + "Style, Background, and Elements for you. Edit the Description "
                        + "first, then generate.  Check BBox editor to rearrange, as needed."
                )

                if isGenerating {
                    Button("Cancel") { generatorTask?.cancel() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !lastGemmaLog.isEmpty {
                    Button {
                        showGemmaLog = true
                    } label: {
                        Image(systemName: "text.alignleft")
                    }
                    .buttonStyle(.bordered)
                    .iconLabel("Gemma Log", help: "Show Gemma generation log")
                }
                Spacer()
            }
            .sheet(isPresented: $showGemmaLog) {
                NavigationStack {
                    ScrollView {
                        Text(lastGemmaLog)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle("Gemma Log")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showGemmaLog = false }
                        }
                    }
                }
                .frame(width: 680, height: 500)
            }

            if let err = generateError {
                ScrollView {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                .padding(6)
                .background(Color.red.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    // MARK: - Methods (other_method)

    private func styleTextField(
        _ label: String, keyPath: WritableKeyPath<IdeogramCaptionStyle, String?>
    ) -> some View {
        let binding = Binding<String>(
            get: { caption.styleDescription?[keyPath: keyPath] ?? "" },
            set: { setStyle(keyPath, $0) }
        )
        return styleFieldRow(label, placeholder: label.lowercased() + "…", text: binding)
    }

    /// A labeled single-line field with a fixed-width label column so every Style
    /// row aligns, using the native rounded-border field style from the Flux panel.
    private func styleFieldRow(
        _ label: String, placeholder: String, text: Binding<String>
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
                .padding(.top, 6)
            GrowingPromptField(
                text: text,
                placeholder: placeholder,
                label: label,
                hint: label,
                minHeight: 22
            )
        }
    }

    // MARK: - Private-state actions

    private func pasteJSONFailed(_ message: String) -> AppAlert {
        AppAlert(title: String(localized: "Couldn't Paste the Caption", comment: "Alert title"), message: message)
    }

    /// Parses a caption payload from the clipboard into the structured fields.
    /// Leaves plain-text mode (the pasted JSON drives the structured editor).
    private func pasteJSON() {
        guard let raw = NSPasteboard.general.string(forType: .string),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            jsonPasteError = pasteJSONFailed(String(localized: "The clipboard is empty.", comment: "Paste JSON failed"))
            return
        }
        guard let parsed = parseCaptionJSON(from: raw) else {
            jsonPasteError = pasteJSONFailed(String(
                localized: "The clipboard doesn't hold an Ideogram caption. Copy one with JSON ▸ Copy, then paste again.",
                comment: "Paste JSON failed"
            ))
            return
        }
        replaceCaption(name: String(localized: "Paste Caption", comment: "Undo action name: caption JSON pasted")) {
            caption = parsed
            usePlainPrompt = false
        }
    }

    /// Runs `change` on the caption as one step Edit ▸ Undo takes back.
    private func replaceCaption(name: String, _ change: () -> Void) {
        let captionBinding = $caption
        let plainBinding = $usePlainPrompt
        let before = (caption: caption, usePlainPrompt: usePlainPrompt)
        change()
        let after = (caption: caption, usePlainPrompt: usePlainPrompt)
        guard after != before else { return }
        UndoRegistration.register(
            undoManager, name: name,
            undo: {
                captionBinding.wrappedValue = before.caption
                plainBinding.wrappedValue = before.usePlainPrompt
            },
            redo: {
                captionBinding.wrappedValue = after.caption
                plainBinding.wrappedValue = after.usePlainPrompt
            }
        )
    }

    /// Debounces a write of the current prompt state to the persistent store so
    /// in-progress edits survive an app quit without a generate. Coalesces rapid
    /// edits (typing, dragging a bbox) into one write 500 ms after the last change.
    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            persistPromptState()
        }
    }

    /// Mirrors the prompt-state writes the generate handler performs, so the
    /// restored-on-launch values match what the user last had on screen.
    private func persistPromptState() {
        settings.lastForms.ideogram4.caption = caption
        settings.lastForms.ideogram4.plainPrompt = plainPrompt
        settings.lastForms.ideogram4.usePlainPrompt = usePlainPrompt
    }

    private func startGenerate() {
        generateError = nil
        isGenerating = true
        let desc = caption.highLevelDescription
        let generator = IdeogramCaptionGenerator()
        generatorTask = Task { @MainActor in
            do {
                let result = try await generator.generate(from: desc, settings: settings, downloads: downloads)
                // A reply that lands just as the editor closes must not overwrite the caption.
                try Task.checkCancellation()
                lastGemmaLog = generator.lastLog
                replaceCaption(name: String(localized: "Generate Caption", comment: "Undo action name: Gemma filled the caption")) {
                    caption.highLevelDescription = result.highLevelDescription
                    if let style = result.styleDescription {
                        caption.styleDescription = style
                    }
                    caption.compositionalDeconstruction.background =
                        result.compositionalDeconstruction.background
                    if !result.compositionalDeconstruction.elements.isEmpty {
                        caption.compositionalDeconstruction.elements =
                            result.compositionalDeconstruction.elements
                    }
                }
            } catch is CancellationError {
                // User cancelled — the subprocess was terminated; no error to show.
                lastGemmaLog = generator.lastLog
            } catch {
                lastGemmaLog = generator.lastLog
                generateError = error.localizedDescription
            }
            isGenerating = false
        }
    }
}
