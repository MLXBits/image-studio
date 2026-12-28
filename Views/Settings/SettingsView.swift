import SwiftUI

extension Notification.Name {
    /// Switches an open Settings window to a tab; the object is a ``SettingsDestination``.
    static let openSettingsTab = Notification.Name("MLXBitsImageStudio.openSettingsTab")
}

/// Where a button elsewhere in the app sends Settings: a tab and, for LoRAs, a family.
struct SettingsDestination {
    var tab: SettingsView.SettingsTab
    var loraFamily: ModelFamily?

    /// Opens Settings here: `openSettings` brings the window up, and the tab switch
    /// follows on the next turn, once the window is listening.
    func open(with openSettings: OpenSettingsAction) {
        openSettings()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .openSettingsTab, object: self)
        }
    }
}

struct SettingsView: View {
    private enum LoraTabMode: String, CaseIterable, Identifiable {
        case library = "Library"
        case stacks = "Stacks"
        var id: String {
            rawValue
        }
    }

    @Environment(AppSettings.self) private var settings
    @Environment(ProfileStore.self) private var profiles
    @Environment(GalleryStore.self) private var gallery
    @Environment(MfluxDriverController.self) private var driverController
    @Environment(LoraLibraryStore.self) private var loraLibrary
    @Environment(\.openWindow) private var openWindow
    /// Kept between launches (HIG-W1-06).
    @AppStorage("settingsTab") private var selectedTab: SettingsTab = .generation
    /// The LoRAs tab's family: the main window's when Settings opens.
    @State private var loraFamily: ModelFamily = .flux
    @State private var loraTabMode: LoraTabMode = .library
    @State private var libraryError: String?
    /// ComfyUI discovery shared by the Models tab (file pickers) and the LoRAs tab (which server LoRAs still exist).
    @State private var comfyModels = ComfyModelStore()

    var body: some View {
        TabView(selection: $selectedTab) {
            generationTab
                .tabItem { Label(SettingsTab.generation.title, systemImage: Symbol.generate) }
                .tag(SettingsTab.generation)

            ModelDefaultsView()
                .environment(settings)
                .tabItem { Label(SettingsTab.models.title, systemImage: "cpu") }
                .tag(SettingsTab.models)

            lorasTab
                .tabItem { Label(SettingsTab.loras.title, systemImage: "square.stack.3d.up") }
                .tag(SettingsTab.loras)

            DownloadsSettingsTab()
                .tabItem { Label(SettingsTab.downloads.title, systemImage: "arrow.down.circle") }
                .tag(SettingsTab.downloads)

            Form { PromptLLMSettingsView() }
                .formStyle(.grouped)
                .tabItem { Label(SettingsTab.promptAssistant.title, systemImage: "text.bubble") }
                .tag(SettingsTab.promptAssistant)

            advancedTab
                .tabItem { Label(SettingsTab.advanced.title, systemImage: Symbol.settings) }
                .tag(SettingsTab.advanced)
        }
        // Taller on demand: the grouped forms and the LoRA library scroll less
        // (HIG-W1-21). The width stays, so rows keep their layout.
        .frame(width: 560)
        .frame(minHeight: 460, idealHeight: 560, maxHeight: .infinity)
        .environment(comfyModels)
        .onAppear {
            settings.isSettingsWindowOpen = true
            loraFamily = pickedFamily
            // Runs in the discovery task right after the lists are stored. Cataloging is idempotent (deduped by
            // path), so a rediscovery never clobbers edits; it also records which server LoRAs still exist.
            comfyModels.onLorasDiscovered = { names, baseURL in
                loraLibrary.catalogServerLoras(names: names, baseURL: baseURL)
            }
        }
        // The LoRAs tab shows the main window's family, and follows its picker.
        .onChange(of: pickedFamily) { _, family in loraFamily = family }
        .onExitCommand { NSApp.keyWindow?.performClose(nil) }
        .onDisappear { settings.isSettingsWindowOpen = false }
        .onReceive(NotificationCenter.default.publisher(for: .openSettingsTab)) { note in
            guard let destination = note.object as? SettingsDestination else { return }
            selectedTab = destination.tab
            if let family = destination.loraFamily {
                loraFamily = family
                loraTabMode = .library
            }
        }
        .errorAlert(settings.saveAlert) { settings.dismissSaveAlerts(like: $0) }
    }

    /// The family the main window's model picker selects, as it last saved it; a
    /// custom checkpoint's is the family it loads as.
    private var pickedFamily: ModelFamily {
        settings.lastModel == .custom ? settings.lastCustomBaseModel.family : settings.lastModel.family
    }

    // MARK: - Generation

    private var generationTab: some View {
        @Bindable var s = settings
        return VStack(spacing: 0) {
            Form {
                Section {
                    LabeledContent("Default quality") {
                        MegapixelField(title: "Default quality", value: $s.targetMegapixels)
                    }
                    LabeledContent("Rapid iteration") {
                        MegapixelField(title: "Rapid iteration", value: $s.rapidTargetMegapixels)
                    }
                    Text(presetSizeExample(for: s))
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Canvas Presets")
                } footer: {
                    // One literal, so the String Catalog has it (a `+` concatenation is a String).
                    let bolt = Text(Image(systemName: "bolt.fill")).foregroundStyle(ColorRole.accent)
                    Text(
                        """
                        The aspect-ratio buttons in the parameters size the canvas to this total \
                        area, keeping the ratio. \(bolt) switches them to the rapid-iteration target — \
                        draft fast, then upscale with image-to-image. Each model's step size and \
                        megapixel ceiling still apply on top.
                        """
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    LabeledContent("Batch size shortcut") {
                        Picker("Batch size shortcut", selection: $s.batchShortcutPreset) {
                            Text("3").tag(3)
                            Text("5").tag(5)
                            Text("10").tag(10)
                            Text("Custom").tag(0)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    // A row of its own: beside the picker it was too wide to share the
                    // label's line, and the form wrapped the controls below it.
                    if s.batchShortcutPreset == 0 {
                        LabeledContent("Custom size") {
                            HStack(spacing: 8) {
                                CustomBatchSizeField(count: $s.batchShortcutCustomCount)
                            }
                        }
                    }
                    Text("\(KeyboardShortcutCatalog.generateBatch.symbols) generates this many images at once.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Iteration")
                }

                Section {
                    Toggle("Embed prompt and settings in image files", isOn: $s.embedGenerationSettings)
                    Toggle("Remove prompt and settings when sharing", isOn: $s.removeSettingsWhenSharing)
                } header: {
                    Text("Image Files")
                } footer: {
                    Text(
                        """
                        While “Remove prompt and settings when sharing” is off, images you copy, share \
                        or drag out carry whatever the file holds. Older images can include folder paths.
                        """
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }

                NotificationSettingsSection()

                Section {
                    HStack {
                        Text(s.outputDir.isEmpty ? "No folder chosen" : s.outputDir)
                            .foregroundStyle(s.outputDir.isEmpty ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Change…") { Task { await changeLibraryFolder() } }
                            .disabled(profiles.switchBlockReason != nil)
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.outputDir)])
                        }
                        .disabled(s.outputDir.isEmpty || profiles.isLibraryMissing)
                        // A popover of advice, not the first-run sheet (HIG-W4-06).
                        InfoButton(
                            title: String(localized: "Library Folder", comment: "Settings: the library folder's info popover"),
                            description: String(
                                localized: """
                                Where this profile's generated images, their settings and the gallery's folders \
                                are saved. Avoid ~/Desktop and ~/Documents if iCloud Drive syncs them and you \
                                don't want generated images uploaded.
                                """,
                                comment: "Settings: the library folder's info popover"
                            )
                        )
                    }
                    if let reason = profiles.switchBlockReason {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    }
                    if let libraryError {
                        StatusLabel(verbatim: libraryError, role: .warning)
                    } else if s.outputDir.isEmpty {
                        StatusLabel("No library folder set — images won't be saved.", role: .warning)
                    } else if profiles.libraryStatus == .noAccess {
                        StatusLabel(
                            "Choose this folder again with Change… to give the app access.",
                            role: .warning, systemImage: "lock.fill"
                        )
                    } else if profiles.isLibraryMissing {
                        StatusLabel(
                            "This folder isn't there — reconnect its drive or choose another.",
                            role: .warning
                        )
                    }
                    LabeledContent("Default folder") {
                        FolderComboBox(
                            text: $s.defaultBoard,
                            options: gallery.boards.filter { $0 != "Default" },
                            placeholder: "Default"
                        )
                    }
                } header: {
                    Text("Library: \(profiles.activeProfile?.name ?? "")")
                } footer: {
                    Text("Tip: if iCloud Drive syncs your Desktop and Documents, choose a folder "
                        + "outside them so generated images aren't uploaded.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }

    // MARK: - LoRAs

    private var lorasTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The family is a menu, not a segmented control: five equal-width segments sized to
            // "Qwen Image 2.1" overflow the 560pt window, which centres the column and clips both edges.
            HStack {
                Picker("LoRA settings view", selection: $loraTabMode) {
                    ForEach(LoraTabMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Spacer()

                if settings.comfyBackendEnabled[loraFamily.id] == true {
                    Button {
                        refreshServerLoras()
                    } label: {
                        Image(systemName: Symbol.refresh)
                    }
                    .buttonStyle(.iconButton)
                    .disabled(comfyModels.status == .loading)
                    .iconLabel(
                        "Refresh Server LoRAs",
                        help: "Re-read the server's LoRA list: adds new files, and marks removed ones so you can remove them here"
                    )
                }

                Picker("Model family", selection: $loraFamily) {
                    ForEach(ModelFamily.generative, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu)
                .fixedSize()
            }

            switch loraTabMode {
            case .library:
                LoraLibraryEditorView(family: loraFamily)
            case .stacks:
                LoraStacksEditorView(family: loraFamily)
            }
        }
        // Pin the controls to the top; without a greedy child (e.g. the empty
        // Stacks state) the VStack would otherwise float to the vertical center.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding()
        // Re-read on every visit, so a file removed on the server shows as removable without a trip to Models.
        .onAppear { refreshServerLoras() }
    }

    // MARK: - Advanced

    /// How the app runs: Python, MLX's memory, the warm model and the logs.
    private var advancedTab: some View {
        @Bindable var s = settings
        return Form {
            PythonSettingsSection()

            Section {
                LabeledContent("Metal cache limit") {
                    HStack(spacing: 4) {
                        TextField("0", value: $s.mlxCacheLimitGB, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                            .multilineTextAlignment(.trailing)
                        Text("GB")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("MLX")
            } footer: {
                Text(
                    "Limits how much GPU memory MLX keeps in its buffer pool between operations. " +
                        "0 = unlimited (default). Set to 4–8 GB if other apps are competing for memory."
                )
                .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Keep model warm between generations", isOn: $s.keepModelWarm)
                    .onChange(of: s.keepModelWarm) { _, enabled in
                        // Re-arm a driver that failed earlier (e.g. after the
                        // user fixed the binary directory).
                        if enabled {
                            driverController.resetAvailability()
                        }
                    }
                if s.keepModelWarm {
                    LabeledContent("Evict after idle") {
                        HStack(spacing: 4) {
                            TextField("10", value: $s.warmIdleMinutes, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 60)
                                .multilineTextAlignment(.trailing)
                            Text("min")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker("Text encoder", selection: $s.warmTextEncoderPolicy) {
                        ForEach(WarmTextEncoderPolicy.allCases, id: \.self) { policy in
                            Text(policy.displayName).tag(policy)
                        }
                    }
                }
            } header: {
                Text("Keep Model Warm")
            } footer: {
                warmModelFooter
            }

            Section("Logs") {
                HStack {
                    Text("Log font size")
                    Slider(value: $s.logFontSize, in: 10 ... 18)
                        .accessibilityLabel("Log font size")
                        .onChange(of: s.logFontSize) { _, v in s.logFontSize = round(v) }
                    SliderValueField(value: $s.logFontSize, range: 10 ... 18, step: 1, fractionDigits: 0, label: "Log font size value")
                    Text("pt")
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Footer for the Keep Model Warm section: what "warm" means, where it
    /// first appears (HIG-W8-15), and a memory warning on smaller Macs (per the
    /// warm-driver plan: caution at ≤32 GB) with a glyph, not an emoji (HIG-W8-16).
    private var warmModelFooter: some View {
        let physicalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        return VStack(alignment: .leading, spacing: 4) {
            Text("""
            A warm model stays loaded between runs, so back-to-back generations skip loading it. \
            Low-RAM runs, FLUX custom checkpoints and edits with no reference image still load \
            the model each time. 0 min keeps it loaded however long the app is idle.
            """)
            if physicalGB <= 33 {
                Label {
                    Text("""
                    This Mac has \(physicalGB, format: .number.precision(.fractionLength(0))) GB of memory. \
                    A warm 9B model leaves little for other apps.
                    """)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
            }
        }
    }

    // MARK: - Helpers

    /// Grounds the two targets in real numbers, using the picked model's constraints —
    /// the step size differs per family, so 1 MP is not one size everywhere.
    private func presetSizeExample(for s: AppSettings) -> String {
        let model = s.lastModel == .custom ? s.lastCustomBaseModel : s.lastModel
        let constraints = model.dimensionConstraints
        let full = constraints.dimensions(ratio: 1, megapixels: s.targetMegapixels)
        let rapid = constraints.dimensions(ratio: 1, megapixels: s.rapidTargetMegapixels)
        return "\(model.displayName) at 1:1 → \(full.width)×\(full.height),"
            + " \(rapid.width)×\(rapid.height) rapid."
    }

    /// Points the active profile at another folder, after the same checks as
    /// New Profile (not the same as, inside, or containing another library).
    private func changeLibraryFolder() async {
        // The picker leaves other windows usable, so a profile switch can land
        // while it is up: the folder was chosen for this profile only.
        let profileID = profiles.activeProfileID
        guard let path = await LibraryFolderPanel.choose(
            title: "Choose Library Folder",
            message: "Images for “\(profiles.activeProfile?.name ?? "")” will be saved here.",
            near: settings.outputDir,
            access: profiles.fileAccess
        ), profiles.activeProfileID == profileID else { return }
        libraryError = profiles.changeActiveLibrary(to: path)?.message
    }

    /// Re-reads the server's model and LoRA lists when any family routes to ComfyUI.
    private func refreshServerLoras() {
        let url = settings.comfyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.comfyBackendEnabled.values.contains(true), !url.isEmpty else { return }
        comfyModels.refresh(baseURL: url)
    }
}
