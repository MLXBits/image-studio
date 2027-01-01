import SwiftUI

/// The Models window: every model under its family, with what is cached.
struct ModelManagerView: View {
    static let windowID = "model-manager"
    static let sidebarMinWidth: CGFloat = 250
    /// Wide enough that no quant row squeezes its buttons.
    static let detailMinWidth: CGFloat = 570

    @Environment(AppSettings.self) private var settings
    @Environment(WeightDownloadStore.self) private var weightDownloads
    @Environment(ModelManagerRouter.self) private var router
    @Environment(ModelDownloadStore.self) private var modelDownloads

    /// mflux's SeedVR2 download specs, probed once per window appearance.
    @State private var seedVR2Specs: [String: HFDownloadSpec]?
    @State private var seedVR2Probing = true
    @State private var diskBytes: Int64 = 0
    /// View ▸ Show Sidebar (⌃⌘S) reads and sets it while this window is in front.
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var router = router
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $router.selection) {
                ForEach(ModelInventory.sections) { section in
                    Section(section.title) {
                        ForEach(section.models, id: \.self) { model in
                            ModelManagerListRow(row: row(for: model), isDownloading: isDownloading(model))
                                .tag(ModelManagerRouter.Item.model(model))
                        }
                    }
                }
                Section("Custom") {
                    toolRow(
                        "Custom",
                        chips: [],
                        note: router.mainCustom.repo.isEmpty ? nil : ModelSelection.shortName(of: router.mainCustom.repo)
                    )
                    .tag(ModelManagerRouter.Item.custom)
                }
                Section("Tools") {
                    toolRow("SeedVR2", chips: seedVR2Chips).tag(ModelManagerRouter.Item.seedVR2)
                    toolRow(Terms.kandinsky, chips: kandinskyChips).tag(ModelManagerRouter.Item.kandinsky)
                    toolRow("Gemma", chips: gemmaCached ? ["✓"] : []).tag(ModelManagerRouter.Item.gemma)
                }
            }
            .navigationSplitViewColumnWidth(min: Self.sidebarMinWidth, ideal: 280)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ModelManagerFooter(hubDir: settings.hfHubDir, savedDir: settings.effectiveMfluxCacheDir, bytes: diskBytes)
            }
        } detail: {
            // A quant row measures 513pt at its narrowest (Download + Use), plus the pane's 40pt padding.
            detail.frame(minWidth: Self.detailMinWidth)
        }
        // No hand-summed minWidth: the split view adds the sidebar's own chrome to the column minimums.
        // A sum of the two columns alone squeezed the sidebar and cut its leading edge.
        .frame(minHeight: 420)
        .focusedSceneValue(\.modelsSidebar, PanelToggle(isShowing: columnVisibility != .detailOnly) {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        })
        // No Escape-to-close: ⌘W closes the window, and Escape stays with the
        // field or list that has focus (HIG-W1-13).
        .task(id: "\(weightDownloads.revision) \(settings.hfHubDir.path)") {
            await HFCacheVerdictStore.shared.refresh(settings: settings)
        }
        .task {
            let python = try? settings.toolchain.mfluxInterpreter()
            let script = Bundle.main.url(forResource: "hf_cache_probe", withExtension: "py")
            let names = SeedVR2DetailView.sizes.map(\.name)
            seedVR2Specs = await Task.detached {
                script.flatMap { MfluxProbes.downloadSpecs(python: python, script: $0, names: names) }
            }.value
            seedVR2Probing = false
        }
        .task(id: diskKey) {
            let hubDir = settings.hfHubDir
            let seedVR2Repo = seedVR2Specs?.values.first?.repo
            let gemmaRepo = FileAccessPath.isLocal(settings.gemmaModel) ? nil : settings.gemmaModel
            let folders = ModelInventory.listedRepoFolders(hubDir: hubDir, seedVR2Repo: seedVR2Repo, gemmaRepo: gemmaRepo)
            let saved = ModelInventory.legacySavedFolders(cacheDir: settings.effectiveMfluxCacheDir)
            let bytes = await Task.detached {
                ModelInventory.diskBytes(repoFolders: folders) + ModelInventory.folderBytes(saved)
            }.value
            // A newer key cancelled this scan; its own result is the one to show.
            guard !Task.isCancelled else { return }
            diskBytes = bytes
        }
        .onDisappear { weightDownloads.dismissFinished() }
        .onChange(of: router.selection) { old, _ in
            switch old {
            case let .model(previous): weightDownloads.dismissFinished(previous)
            case .seedVR2: weightDownloads.dismissFinished(upscaler: .seedvr2)
            case .kandinsky: weightDownloads.dismissFinished(upscaler: .kandinsky)
            case .custom, .gemma, nil: break
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch router.selection {
        case let .model(model): ModelManagerDetailView(model: model).id(model)
        case .custom: CustomModelDetailView()
        case .seedVR2: SeedVR2DetailView(specs: seedVR2Specs, loading: seedVR2Probing)
        case .kandinsky: KandinskyDetailView()
        case .gemma: GemmaDetailView()
        case nil: ContentUnavailableView("Select a Model", systemImage: "square.stack.3d.down.right")
        }
    }

    private var seedVR2Chips: [String] {
        SeedVR2DetailView.sizes.compactMap { size in
            let cached = seedVR2Specs?[size.name].map { ModelInventory.isCached($0, hubDir: settings.hfHubDir) } ?? false
            return cached ? size.label : nil
        }
    }

    /// The sizes on disk, at any precision.
    private var kandinskyChips: [String] {
        _ = weightDownloads.revision
        return KandinskyModel.allCases.filter { model in
            KandinskyModel.quantizeLevels.contains { model.isOnDisk(quantize: $0, hubDir: settings.hfHubDir) }
        }
        .map(\.sizeLabel)
    }

    private var diskKey: String {
        let repo = seedVR2Specs?.values.first?.repo ?? ""
        let saved = settings.effectiveMfluxCacheDir.path
        return "\(weightDownloads.revision) \(settings.hfHubDir.path) \(saved) \(repo) \(settings.gemmaModel) \(gemmaDownloading)"
    }

    /// Flips when a Gemma fetch starts or ends, so the chip and disk total recompute.
    private var gemmaDownloading: Bool {
        modelDownloads.active[settings.gemmaModel] != nil
    }

    private var gemmaCached: Bool {
        _ = gemmaDownloading
        return !FileAccessPath.isLocal(settings.gemmaModel)
            && ModelDownloadStore.hasCachedWeights(repo: settings.gemmaModel, hubDir: settings.hfHubDir)
    }

    private func toolRow(_ title: String, chips: [String], note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).lineLimit(1)
            ModelManagerRowDetail(chips: chips, note: note)
        }
    }

    private func row(for model: FluxModelVariant) -> ModelRow {
        settings.inventoryRow(for: model)
    }

    private func isDownloading(_ model: FluxModelVariant) -> Bool {
        weightDownloads.runs.contains { target, run in
            if case let .weights(variant, _) = target {
                return variant == model && run.phase == .running
            }
            return false
        }
    }
}
