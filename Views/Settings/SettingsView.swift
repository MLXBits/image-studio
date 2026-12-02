import SwiftUI

extension Notification.Name {
    static let openSettingsAdvancedTab = Notification.Name("MLXBitsImageStudio.openSettingsAdvancedTab")
}

struct SettingsView: View {
    enum SettingsTab: String, CaseIterable, Identifiable {
        case generation = "Generation"
        case models = "Models"
        case loras = "LoRAs"
        case advanced = "Advanced"
        var id: String {
            rawValue
        }
    }

    private enum LoraTabMode: String, CaseIterable, Identifiable {
        case library = "Library"
        case stacks = "Stacks"
        var id: String {
            rawValue
        }
    }

    /// Whether the window is on screen. It shows its own save alert, so the main
    /// window holds back its copy meanwhile.
    private(set) static var isOpen = false

    @Environment(AppSettings.self) private var settings
    @Environment(ProfileStore.self) private var profiles
    @Environment(GalleryStore.self) private var gallery
    @Environment(MfluxDriverController.self) private var driverController
    @Environment(LoraLibraryStore.self) private var loraLibrary
    @Environment(\.openWindow) private var openWindow
    @State private var selectedTab: SettingsTab = .generation
    @State private var showingOutputDirPrompt: Bool = false
    @State private var loraFamily: ModelFamily = .flux
    @State private var loraTabMode: LoraTabMode = .library
    @State private var hfTokenDraft: String = ""
    @FocusState private var hfTokenFocused: Bool
    @AppStorage(UpdateChecker.autoCheckKey) private var autoCheckForUpdates = true
    @State private var libraryError: String?
    /// ComfyUI discovery shared by the Models tab (file pickers) and the LoRAs tab (which server LoRAs still exist).
    @State private var comfyModels = ComfyModelStore()

    var body: some View {
        TabView(selection: $selectedTab) {
            generationTab
                .tabItem { Label("Generation", systemImage: "wand.and.stars") }
                .tag(SettingsTab.generation)

            ModelDefaultsView()
                .environment(settings)
                .tabItem { Label("Models", systemImage: "cpu") }
                .tag(SettingsTab.models)

            lorasTab
                .tabItem { Label("LoRAs", systemImage: "square.stack.3d.up") }
                .tag(SettingsTab.loras)

            advancedTab
                .tabItem { Label("Advanced", systemImage: "gearshape") }
                .tag(SettingsTab.advanced)
        }
        .frame(width: 560, height: 460)
        .environment(comfyModels)
        .onAppear {
            Self.isOpen = true
            // Runs in the discovery task right after the lists are stored. Cataloging is idempotent (deduped by
            // path), so a rediscovery never clobbers edits; it also records which server LoRAs still exist.
            comfyModels.onLorasDiscovered = { names, baseURL in
                loraLibrary.catalogServerLoras(names: names, baseURL: baseURL)
            }
        }
        .onExitCommand { NSApp.keyWindow?.performClose(nil) }
        .onDisappear { Self.isOpen = false }
        .onReceive(NotificationCenter.default.publisher(for: .openSettingsAdvancedTab)) { _ in
            selectedTab = .advanced
        }
        .sheet(isPresented: $showingOutputDirPrompt) {
            OutputDirectoryPromptView(isPresented: $showingOutputDirPrompt)
                .environment(settings)
                .environment(profiles)
        }
        .alert("Could not save settings", isPresented: Binding(
            get: { settings.saveError != nil },
            set: {
                if !$0 {
                    settings.saveError = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(settings.saveError ?? "")
        }
    }

    // MARK: - Generation

    private var generationTab: some View {
        @Bindable var s = settings
        return VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Default model", selection: $s.defaultModel) {
                        ForEach(FluxModelVariant.allModels, id: \.self) { v in
                            Text(v.displayName).tag(v)
                        }
                    }
                    .pickerStyle(.menu)
                    Text("Steps, guidance, quantize, low RAM, and canvas size are configured per-model in the Models tab.")
                        .font(.caption).foregroundStyle(.tertiary)
                } header: {
                    Text("Model")
                }

                Section {
                    LabeledContent("Default quality") {
                        megapixelField(value: $s.targetMegapixels)
                    }
                    LabeledContent("Rapid iteration") {
                        megapixelField(value: $s.rapidTargetMegapixels)
                    }
                    Text(presetSizeExample(for: s))
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Canvas Presets")
                } footer: {
                    Text(
                        "The aspect-ratio buttons in the params panel size the canvas to this total "
                            + "area, keeping the ratio. ⚡ switches them to the rapid-iteration target — "
                            + "draft fast, then upscale with img-2-img. Each model's step size and "
                            + "megapixel ceiling still apply on top."
                    )
                    .font(.caption).foregroundStyle(.tertiary)
                }

                Section {
                    LabeledContent("Batch Size Shortcut") {
                        HStack(spacing: 8) {
                            Picker("", selection: $s.batchShortcutPreset) {
                                Text("3").tag(3)
                                Text("5").tag(5)
                                Text("10").tag(10)
                                Text("Custom").tag(0)
                            }
                            .pickerStyle(.segmented)
                            .fixedSize()
                            if s.batchShortcutPreset == 0 {
                                TextField("", value: $s.batchShortcutCustomCount, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 56)
                                    .onChange(of: s.batchShortcutCustomCount) { _, v in
                                        s.batchShortcutCustomCount = v.clamped(to: AppSettings.batchShortcutCustomRange)
                                    }
                            }
                        }
                    }
                    Text("\(KeyboardShortcutCatalog.generateBatch.symbols) generates this many images at once.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Iteration")
                }

                Section {
                    HStack {
                        Text(s.outputDir.isEmpty ? "No folder chosen" : s.outputDir)
                            .foregroundStyle(s.outputDir.isEmpty ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Change…") { changeLibraryFolder() }
                            .disabled(profiles.switchBlockReason != nil)
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.outputDir)])
                        }
                        .disabled(s.outputDir.isEmpty || profiles.isLibraryMissing)
                        Button {
                            showingOutputDirPrompt = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.iconButtonCompact)
                        .help("Avoid ~/Desktop and ~/Documents if iCloud Drive syncs them and you don't want generated images uploaded")
                    }
                    if let reason = profiles.switchBlockReason {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    }
                    if let libraryError {
                        Label(libraryError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else if s.outputDir.isEmpty {
                        Label("No library folder set — images won't be saved.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else if profiles.libraryStatus == .noAccess {
                        Label(
                            "Choose this folder again with Change… to give the app access.",
                            systemImage: "lock.fill"
                        )
                        .font(.caption).foregroundStyle(.orange)
                    } else if profiles.isLibraryMissing {
                        Label(
                            "This folder isn't there — reconnect its drive or choose another.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption).foregroundStyle(.orange)
                    }
                    LabeledContent("Default group") {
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
                        .font(.caption).foregroundStyle(.tertiary)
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
                Picker("", selection: $loraTabMode) {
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
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.iconButton)
                    .disabled(comfyModels.status == .loading)
                    .help("Re-read the server's LoRA list: adds new files, and marks removed ones so you can remove them here")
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

    private var advancedTab: some View {
        @Bindable var s = settings
        return Form {
            PythonSettingsSection()

            Section("HuggingFace") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        // Saved on Return, focus loss, a pause in typing or closing, not
                        // per keystroke (each save is a Keychain write). An empty field deletes the token,
                        // as Clear does (HIG-W9-05).
                        SecureField("Paste token here…", text: $hfTokenDraft)
                            .textFieldStyle(.roundedBorder)
                            .focused($hfTokenFocused)
                            .onSubmit(commitHFToken)
                            .onChange(of: hfTokenFocused) { _, focused in
                                if !focused {
                                    commitHFToken()
                                }
                            }
                            // Focus is per window: clicking into the main window leaves
                            // this field focused, so a pause in typing saves too.
                            .task(id: hfTokenDraft) {
                                do {
                                    try await Task.sleep(for: .milliseconds(600))
                                } catch {
                                    return // typed again, or the window closed
                                }
                                commitHFToken()
                            }
                        if !settings.hfToken.isEmpty || !hfTokenDraft.isEmpty {
                            Button("Clear") {
                                hfTokenDraft = ""
                                settings.hfToken = ""
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 3) {
                        Text("Required for gated and private models (e.g. Flux.1 Pro). Stored in the system Keychain. Create one at")
                            .font(.caption).foregroundStyle(.secondary)
                        if let tokenURL = URL(string: "https://huggingface.co/settings/tokens") {
                            Link("huggingface.co/settings/tokens", destination: tokenURL)
                                .font(.caption)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
                .onAppear { hfTokenDraft = settings.hfToken }
                .onDisappear(perform: commitHFToken)

                StorageSettingsRows()

                Toggle("Offline mode (HF_HUB_OFFLINE=1)", isOn: $s.hfOffline)
            }

            // The App Store build updates through the store and never checks GitHub.
            if !BuildFlavor.isAppStore {
                Section {
                    Toggle("Check for updates when the app opens", isOn: $autoCheckForUpdates)
                } header: {
                    Text("Updates")
                } footer: {
                    Text("Asks GitHub whether a newer release exists. The request carries no personal data.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }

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
                .font(.caption).foregroundStyle(.tertiary)
            }

            PromptLLMSettingsView()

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
                Text(warmModelFooter)
                    .font(.caption).foregroundStyle(.tertiary)
            }

            Section("UI") {
                HStack {
                    Text("Log font size")
                    Slider(value: $s.logFontSize, in: 10 ... 18)
                        .onChange(of: s.logFontSize) { _, v in s.logFontSize = round(v) }
                    Text("\(Int(s.logFontSize))pt").monospacedDigit().frame(width: 35)
                }
            }

            Section("Support") {
                LabeledContent("Every feature is free.") {
                    Button("Support MLXBits Image Studio…") { openWindow(id: SupportView.windowID) }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Footer for the Keep Model Warm section, with a memory warning on
    /// smaller Macs (per the warm-driver plan: caution at ≤32 GB).
    private var warmModelFooter: String {
        var text = "Runs generations in a persistent driver so the model stays loaded between "
            + "jobs — back-to-back generations skip the model load. Low-RAM jobs, FLUX custom "
            + "checkpoints and edits with no reference image still use the one-shot CLI. "
            + "0 min = never evict on idle."
        let physicalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        if physicalGB <= 33 {
            text += String(
                format: " ⚠️ This Mac has %.0f GB unified memory — a warm 9B model leaves "
                    + "little headroom for other apps.",
                physicalGB
            )
        }
        return text
    }

    // MARK: - Helpers

    private func commitHFToken() {
        guard hfTokenDraft != settings.hfToken else { return }
        settings.hfToken = hfTokenDraft
    }

    private func megapixelField(value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            // The title of a `value:format:` field is a *label*, not placeholder text —
            // left visible it renders beside the box and wraps ("0.2 5").
            TextField("", value: value, format: .number.precision(.fractionLength(0 ... 2)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 60)
                .multilineTextAlignment(.trailing)
                .onChange(of: value.wrappedValue) { _, v in
                    let clamped = DimensionConstraints.clampMegapixels(v)
                    if clamped != v {
                        value.wrappedValue = clamped
                    }
                }
            Text("MP")
                .foregroundStyle(.secondary)
        }
    }

    /// Grounds the two targets in real numbers, using the default model's constraints —
    /// the step size differs per family, so 1 MP is not one size everywhere.
    private func presetSizeExample(for s: AppSettings) -> String {
        let constraints: DimensionConstraints = s.defaultModel.isFlux ? .flux2 : .legacy
        let full = constraints.dimensions(ratio: 1, megapixels: s.targetMegapixels)
        let rapid = constraints.dimensions(ratio: 1, megapixels: s.rapidTargetMegapixels)
        return "\(s.defaultModel.displayName) at 1:1 → \(full.width)×\(full.height),"
            + " \(rapid.width)×\(rapid.height) rapid."
    }

    /// Points the active profile at another folder, after the same checks as
    /// New Profile (not the same as, inside, or containing another library).
    private func changeLibraryFolder() {
        guard let path = LibraryFolderPanel.choose(
            title: "Choose Library Folder",
            message: "Images for “\(profiles.activeProfile?.name ?? "")” will be saved here.",
            near: settings.outputDir,
            access: profiles.fileAccess
        ) else { return }
        libraryError = profiles.changeActiveLibrary(to: path)?.message
    }

    /// Re-reads the server's model and LoRA lists when any family routes to ComfyUI.
    private func refreshServerLoras() {
        let url = settings.comfyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.comfyBackendEnabled.values.contains(true), !url.isEmpty else { return }
        comfyModels.refresh(baseURL: url)
    }
}
