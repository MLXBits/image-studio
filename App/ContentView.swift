// swiftlint:disable file_length
import AppKit
import SwiftUI

// MARK: - ContentView

struct ContentView: View {
    /// Identifies a pending box-overlay editor session (image + its generation dims).
    private struct BoxOverlayContext: Identifiable {
        let id = UUID()
        let image: NSImage
        let width: Int
        let height: Int
    }

    /// One or more source images awaiting the Upscale sheet. Holds more than
    /// one when the user upscales a gallery multi-selection; the sheet's chosen
    /// settings apply to every source.
    private struct UpscaleTarget: Identifiable {
        let id = UUID()
        let sources: [UpscaleSheet.Source]
    }

    /// Below this window width the residency pills drop their text into their tooltips.
    /// The toolbar can't shrink an item, only move it into its overflow, and a custom
    /// view can't go there: the pill would vanish. Tuned by eye on a 14" display.
    private static let pillLabelsMinWindowWidth: CGFloat = 1300

    @Environment(AppSettings.self) private var settings
    @Environment(ProfileStore.self) private var profiles
    @Environment(FamilyRegistry.self) private var families
    @Environment(GalleryStore.self) private var gallery
    @Environment(\.undoManager) private var undoManager
    @Environment(GenerationCoordinator.self) private var coordinator
    @Environment(TimingStore.self) private var timing
    @Environment(MfluxDriverController.self) private var driverController
    @Environment(LoraLibraryStore.self) private var loraLibrary
    @Environment(UpdateChecker.self) private var updates
    @Environment(BackendModelStore.self) private var backendModels
    @Environment(ModelManagerRouter.self) private var router
    @Environment(MainWindowRequests.self) private var requests
    @Environment(ModelDownloadStore.self) private var modelDownloads
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    @State private var previewState: PreviewState = .idle
    @State private var selectedGalleryItem: GalleryItem?
    /// The queue inspector is up: beside the panes, not over them, so Generate
    /// and the preview stay usable while it shows (HIG-W4-01).
    @State private var showingQueue: Bool = false
    /// Set as the queue opens: the drawer then focuses its list, once. A drawer
    /// that appears for another reason (a family switch) leaves focus alone.
    @State private var queueFocusRequest = false
    /// The family a notification click asked the queue to show, over the form's
    /// family, until the queue closes.
    @State private var queueFamily: ModelFamily?
    /// Whether any sheet is up on this window, a child view's included (HIG-W4-09).
    @State private var windowSheets = WindowSheetObserver()
    /// The window's frame and its screen, for the pane row's widths (HIG-W1-05).
    @State private var windowFrame = MainWindowFrame()
    /// Owned here, not by the Prompt section's button, so hiding the parameters
    /// leaves the panel up (HIG-W1-12).
    @State private var scenarioPanel = ScenarioPanelController()
    /// New / Rename / Remove, as picked from the toolbar's profile menu.
    @State private var profileAction: ProfileAction?
    /// Generate ▸ Remove Finished Jobs asks first: the jobs' logs go with them.
    @State private var confirmingRemoveFinished = false
    @State private var showingOutputDirPrompt: Bool = false
    @AppStorage(ModelsFolderStepView.doneKey) private var modelsFolderStepDone = false
    /// The Models window opens once, when the first-run sheet closes.
    @AppStorage("firstRun.modelManagerShown") private var modelManagerShown = false
    /// Set when the user picks "Upscale…" on an image — presents the Upscale sheet.
    @State private var upscaleTarget: UpscaleTarget?
    @State private var forms = FamilyForms()
    /// Model-picker handlers whose next reset to defaults must be skipped,
    /// because a programmatic change has just written the form itself. That
    /// change is either the launch-time restore of the last-used model or a
    /// gallery replay (Apply Settings / Remix). Each handler consumes its own
    /// entry once. See ``ModelChangeObserver``.
    @State private var suppressedModelObservers: Set<ModelChangeObserver> = []
    /// The precision a "Use this model" switch sets once the picker's reset to defaults has run.
    @State private var pendingUseQuantize: Int?
    @State private var fullSizeImage: NSImage?
    /// The file of `fullSizeImage`, set with it: what a drag out of the viewer hands over.
    @State private var fullSizePath: String?
    /// What VoiceOver says for `fullSizeImage`.
    @State private var fullSizeDescription: String?
    /// The settings of `fullSizeImage`, read when it opened: Copy Info's prompt and seed
    /// while the gallery has yet to list the image (a job's image, before the rescan).
    @State private var fullSizeInfo: ImageMetadataInfo?
    @State private var fullSizeLoadTask: Task<Void, Never>?
    /// Takes the window into real full-screen while the viewer or Compare is up,
    /// so the overlay owns the whole screen and leaves no titlebar to drag.
    @State private var viewerFullScreen = ViewerFullScreenController()
    @State private var comparePair: ComparePair?
    @State private var boxOverlay: BoxOverlayContext?

    /// The user's choice to show the parameters, kept between launches (HIG-W1-06).
    /// They show while the row has room: see ``paramsVisible``. Not `@SceneStorage`:
    /// macOS discards scene state at a quit unless the user keeps windows.
    @AppStorage("showingParams") private var showingParams: Bool = true
    @State private var pendingSelectPath: String?
    /// The profile this view was built for: a profile switch builds a new one. The
    /// previewed image is kept under its key.
    @State private var previewProfileID: UUID?
    /// Waiting for the first scan to bring back the previewed image.
    @State private var restoringPreview = false

    /// The gallery's width, as the user last set it by moving the divider.
    @AppStorage("galleryPanelWidth") private var savedGalleryWidth: Double = 260
    /// The gallery's sort, so the viewer and Compare page in the grid's order (HIG-W6-19).
    @AppStorage("gallerySort") private var gallerySort: GallerySort = .newest
    /// Live width of the pane row.
    @State private var contentWidth: CGFloat = 0
    /// The whole window's width, inspector included: the toolbar spans it.
    @State private var windowWidth: CGFloat = 0

    private var params: ParamsPanelState {
        forms.flux
    }

    private var ideogramParams: Ideogram4ParamsPanelState {
        forms.ideogram4
    }

    private var krea2Params: Krea2ParamsPanelState {
        forms.krea2
    }

    private var zimageParams: ZImageParamsPanelState {
        forms.zimage
    }

    private var qwen21Params: Qwen21ParamsPanelState {
        forms.qwen21
    }

    /// Every family's queue, for queueing, stopping and the hand-off.
    private var queues: FamilyQueues {
        FamilyQueues(
            all: families.all,
            settings: settings, coordinator: coordinator, timing: timing, driverController: driverController
        )
    }

    private var generateAction: GenerateAction {
        GenerateAction(settings: settings, forms: forms, queues: queues, families: families)
    }

    private var replayAction: ReplayAction {
        ReplayAction(forms: forms, suppressedModelObservers: $suppressedModelObservers)
    }

    /// What the menu bar acts on while this window is in front.
    /// Image ▸ View Full Size: closes whatever the viewer shows, and opens the
    /// selected image. Disabled while Compare is up, which the viewer would sit under.
    private var fullSizeToggle: (() -> Void)? {
        // Open, or still opening: a second ⌘Y cancels.
        if fullSizeImage != nil || fullSizeLoadTask != nil {
            return { closeFullSize() }
        }
        guard comparePair == nil, let item = selectedGalleryItem else { return nil }
        return { openFullSize(item) }
    }

    /// A sheet or dialog is up on this window. The flags cover the moment
    /// between asking for one of this view's own and AppKit beginning it.
    private var sheetIsUp: Bool {
        windowSheets.hasSheet || showingOutputDirPrompt || boxOverlay != nil
            || upscaleTarget != nil || profileAction != nil || confirmingRemoveFinished
    }

    private var mainWindowActions: MainWindowActions {
        MainWindowActions(
            sheetIsUp: sheetIsUp,
            canGenerate: canGenerate,
            generate: { generate() },
            generateBatch: { generate(count: $0) },
            showingParams: paramsVisible,
            canToggleParams: canToggleParams,
            toggleParams: { toggleParams() },
            showingQueue: showingQueue,
            toggleQueue: { showingQueue.toggle() },
            showModels: { showModels() },
            showingFullSize: fullSizeImage != nil,
            overlayIsUp: isOverlayShowing,
            toggleFullSize: fullSizeToggle,
            clearFixedSeed: seedIsFixed ? { forms.clearFixedSeeds() } : nil,
            resetParameters: forms.activeDiffersFromModelDefaults(settings: settings) ? { resetParameters() } : nil,
            removeFinishedJobs: { confirmingRemoveFinished = true },
            profileAction: { profileAction = $0 }
        )
    }

    private var paramsPane: some View {
        ParamsPanelView(forms: forms)
            .frame(width: 350)
            .frame(maxHeight: .infinity)
    }

    /// The active family's prompt, which the Scenario Generator's Use fills.
    /// Nil for Ideogram 4, whose caption editor has no generator.
    private var scenarioPrompt: Binding<String>? {
        switch params.modelFamily {
        case .flux, .seedvr2, .kandinsky: Binding { params.prompt } set: { params.prompt = $0 }
        case .krea2: Binding { krea2Params.prompt } set: { krea2Params.prompt = $0 }
        case .zimage: Binding { zimageParams.prompt } set: { zimageParams.prompt = $0 }
        case .qwen21: Binding { qwen21Params.prompt } set: { qwen21Params.prompt = $0 }
        case .ideogram4: nil
        }
    }

    /// Generate ▸ Show Scenario Generator and the Prompt section's button.
    private var scenarioGenerator: PanelToggle? {
        guard let prompt = scenarioPrompt else { return nil }
        let undoManager = undoManager
        return PanelToggle(isShowing: scenarioPanel.isShowing) {
            scenarioPanel.toggle(
                settings: settings, downloads: modelDownloads,
                onSelect: { text in
                    PromptReplacement.replace(
                        prompt, with: text,
                        name: String(localized: "Use Scenario", comment: "Undo action name"),
                        undoManager: undoManager
                    )
                },
                // A scenario batch: one image job per rolled prompt, in the live family.
                onQueue: { prompts in generate(count: prompts.count, scenarioPrompts: prompts) }
            )
        }
    }

    /// Routes the precision picker to the active family's quantize, saving
    /// Ideogram's to its last-used form at once. A custom checkpoint's is its target family's, which
    /// its jobs read.
    private var unifiedQuantize: Binding<Int> {
        Binding(
            get: { forms.active?.quantize ?? params.quantize },
            set: { v in
                forms.active?.quantize = v
                if params.modelFamily == .ideogram4 {
                    settings.lastForms.ideogram4.quantize = v
                }
            }
        )
    }

    /// What the next job generates with, as the model button shows it and the warm driver compares.
    private var currentSelection: ModelSelection {
        .picked(
            params.model, quantize: unifiedQuantize.wrappedValue,
            customRepo: params.customModelRepo, customBase: params.customBaseModel
        )
    }

    /// The active model's source-image item for the gallery and preview menus, or
    /// nil when it has no source input. The active model decides, since
    /// ``useInImg2Img(_:as:)`` feeds its form whatever family the image came from.
    private var sourceImageAction: SourceImageAction? {
        SourceImageInput.forActive(currentSelection, fluxEditMode: params.isEditMode)
            .map { input in SourceImageAction(input: input) { paths in useInImg2Img(paths, as: input) } }
    }

    /// The model button in the toolbar. Its observers live on the window
    /// (``modelObservedContent``): the viewer and Compare hide the toolbar, and a model
    /// change made there must still reset the form.
    private var headerModelButton: some View {
        ModelButton(
            model: params.model,
            customRepo: params.customModelRepo,
            customBase: params.customBaseModel,
            quantize: unifiedQuantize.wrappedValue,
            routesToComfy: settings.runsOnComfy(currentSelection.variant),
            busy: coordinator.activeFamily != nil,
            onOpen: { showModels() },
            onUse: { applyUse($0) }
        )
    }

    private var previewPaneView: some View {
        PreviewPaneView(
            state: previewState,
            onReplay: { sidecar, mode in replay(sidecar, mode) },
            sourceImage: sourceImageAction,
            onStop: { queues.stopRunning() },
            isStopping: queues.isStopping,
            weightFetch: { queues.weightFetch },
            onClear: clearPreview,
            onEditBoxesOverImage: editBoxesOverImage,
            onShowFullSize: { img, description, path in
                fullSizeDescription = description
                fullSizePath = path
                fullSizeInfo = path.map { ImageMetadataInfo(sidecar: AnySidecar.read(forImageAt: $0), path: $0) }
                withAnimation(.easeInOut(duration: 0.2)) { fullSizeImage = img }
            },
            onSetGalleryFlag: { flag in updatePreviewItem { gallery.setFlag(flag, for: [$0], undoManager: undoManager) } },
            onSetGalleryRating: { rating in
                updatePreviewItem { gallery.setRating(rating, for: [$0], undoManager: undoManager) }
            },
            onUpscale: { path in promptUpscale(paths: [path]) },
            onRetry: { previewState.previewedJob.map { queues.restart($0) } },
            hasPrev: galleryNavInfo.hasPrev,
            hasNext: galleryNavInfo.hasNext,
            onNavigatePrev: { navigateGallery(-1) },
            onNavigateNext: { navigateGallery(+1) },
            escapeEnabled: previewEscapeEnabled
        )
    }

    /// Escape should clear the previewed gallery item only when no modal layer sits in
    /// front of it. While a sheet, the box editor, or the full-size overlay is up, those
    /// own the escape key.
    private var previewEscapeEnabled: Bool {
        fullSizeImage == nil && comparePair == nil && !showingOutputDirPrompt && boxOverlay == nil
    }

    private var previewPane: some View {
        previewPaneView.frame(minWidth: previewMinWidth, maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The preview's minimum: it yields for the queue on a tight screen.
    private var previewMinWidth: CGFloat {
        PaneLayout.previewMinWidth(params: paramsVisible, queueOpen: showingQueue, screenWidth: screenWidth)
    }

    private var screenWidth: CGFloat? {
        windowFrame.visibleFrame?.width
    }

    /// The parameters show when the user wants them and the row has room: a window
    /// narrowed past them hides them, and widening it brings them back.
    private var paramsVisible: Bool {
        PaneLayout.paramsVisible(
            preference: showingParams, rowWidth: contentWidth, queueOpen: showingQueue, screenWidth: screenWidth
        )
    }

    /// The window frame that shows the parameters: this one or a wider one. Nil when
    /// the screen can't fit them, or before the window is attached.
    private var paramsFrame: CGRect? {
        guard let frame = windowFrame.frame, let visibleFrame = windowFrame.visibleFrame else { return nil }
        return PaneLayout.frameToShowParams(
            windowFrame: frame, rowWidth: contentWidth, queueOpen: showingQueue, visibleFrame: visibleFrame
        )
    }

    /// False only on a screen too narrow for the parameters, which Show Parameters
    /// can't fix: the command is disabled there.
    private var screenFitsParams: Bool {
        windowFrame.frame == nil || windowFrame.visibleFrame == nil || paramsFrame != nil
    }

    private var canToggleParams: Bool {
        paramsVisible || screenFitsParams
    }

    private var galleryPaneView: some View {
        GenerationGalleryView(
            selectedItem: $selectedGalleryItem,
            modelFilter: params.modelFamily,
            onReplay: { sidecar, mode in replay(sidecar, mode) },
            sourceImage: sourceImageAction,
            onUpscale: { paths in promptUpscale(paths: paths) },
            onSelectBoard: setActiveBoard,
            onClearPreview: clearPreview,
            onCompare: { select, candidate in
                // A viewer still loading would open under Compare.
                fullSizeLoadTask?.cancel()
                fullSizeLoadTask = nil
                withAnimation(.easeInOut(duration: 0.2)) {
                    comparePair = ComparePair(selectId: select.id, candidateId: candidate.id)
                }
            },
            onOpenFullSize: { item in openFullSize(item) },
            isFullSizeShowing: fullSizeImage != nil
        )
    }

    private var galleryPane: some View {
        galleryPaneView
            .frame(minWidth: PaneLayout.galleryMin, maxWidth: PaneLayout.galleryMax, maxHeight: .infinity)
            .background(SplitViewHook(savedGalleryWidth: $savedGalleryWidth, previewMinWidth: previewMinWidth))
    }

    /// App Store first run: the models-folder step is still to come (spec §4).
    private var needsModelsStep: Bool {
        BuildFlavor.isAppStore && !modelsFolderStepDone
    }

    /// The window's content with the model-change observers. They live here, not on the
    /// model button: a toolbar item is torn down while an overlay hides the toolbar, and a
    /// model change made there (Apply Settings, "Use this model") must still reset the form.
    /// Switching the model resets the dependent Flux defaults (steps/guidance/dims).
    private var modelObservedContent: some View {
        mainContent
            // Pattern 5: a committed change of model, precision or custom checkpoint proactively
            // evicts a warm model that no longer matches (debounced in the controller).
            // A flag or rating set anywhere (grid, full-size, Compare, an undo) shows in the preview.
            .onChange(of: gallery.cullRevision) { refreshPreviewItem() }
            .onChange(of: currentSelection.key, initial: true) { _, key in
                driverController.selectionChanged(to: key)
            }
            // The Models window's Custom entry starts its draft from the main window's checkpoint.
            .onChange(of: params.customModelRepo, initial: true) { _, repo in
                router.mainCustom.repo = repo
                if params.model == .custom {
                    settings.lastCustomModelRepo = repo
                }
            }
            .onChange(of: params.customBaseModel, initial: true) { _, target in
                router.mainCustom.loadsAs = target
                if params.model == .custom {
                    settings.lastCustomBaseModel = target
                }
            }
            .onChange(of: params.model) { _, m in
                rememberSelectedModel()
                // Before the guard: a guarded move that wrote no Flux values (another family's
                // replay or undo) still leaves the Flux pair on the model it was set on.
                params.retune(settings: settings)
                // "Use this model" picks a precision with the model. Apply it on the way out, after
                // the reset below (or the family form's early return) has set that family's default.
                defer {
                    if let quantize = pendingUseQuantize {
                        unifiedQuantize.wrappedValue = quantize
                        pendingUseQuantize = nil
                    }
                }
                // The launch-time restore and gallery replays write the form right
                // after moving the picker. Skip the defaults reset for that change so it
                // doesn't overwrite the restored or replayed LoRAs and settings.
                if suppressedModelObservers.remove(.model) != nil {
                    return
                }
                resetForm(for: m)
            }
            // A custom checkpoint runs through whichever family it loads as, so
            // changing that target has to realign the same per-family form state a
            // direct model switch does.
            .onChange(of: params.customBaseModel) { _, target in
                params.retune(settings: settings)
                guard params.model == .custom else { return }
                if suppressedModelObservers.remove(.customBase) != nil {
                    return
                }
                _ = adoptFamilyForm(target)
                params.dropUnusableImg2ImgSource()
            }
    }

    /// Generate ▸ Model (HIG-W2-05): the model button's chevron menu, published by the window.
    private var modelSwitchMenu: ModelSwitchMenuContent {
        ModelSwitchMenuContent(
            settings: settings, model: params.model, customRepo: params.customModelRepo,
            customBase: params.customBaseModel, quantize: unifiedQuantize.wrappedValue,
            busy: coordinator.activeFamily != nil, onOpen: { showModels() }, onUse: { applyUse($0) }
        )
    }

    /// Split into two chains: SwiftUI's type-checker times out on a single modifier
    /// chain this long, so the queue/runner observers live in a second property.
    private var bodyBase: some View {
        modelObservedContent
            // At most one family runs at a time (GenerationCoordinator), so one ID covers them all.
            .onChange(of: queues.activeJobID) { _, id in
                guard id != nil else { return }
                selectedGalleryItem = nil
                restoreActiveJobPreview()
            }
            // References change after launch too; keep them undeletable in the gallery.
            .onChange(of: forms.lockedSourcePaths) { _, paths in
                gallery.lockedPaths = paths
            }
            // The Models window's "Use this model", while this window is open.
            .onChange(of: router.pendingUse) { _, request in
                guard let request else { return }
                router.pendingUse = nil
                applyUse(request)
            }
            .sheet(
                isPresented: $showingOutputDirPrompt,
                onDismiss: {
                    guard !modelManagerShown else { return }
                    modelManagerShown = true
                    router.show(.model(.flux3Klein), open: openWindow)
                },
                content: {
                    OutputDirectoryPromptView(
                        isPresented: $showingOutputDirPrompt,
                        includeModelsStep: needsModelsStep,
                        startAtModelsStep: !settings.outputDir.isEmpty
                    )
                    .environment(settings)
                    .environment(profiles)
                }
            )
            .sheet(item: $boxOverlay) { ctx in
                boxOverlaySheet(ctx)
            }
            .onAppear {
                // Arm the suppression only when the restore will actually change
                // the model (and thus fire onChange). If lastModel already equals
                // the initial default, onChange won't fire and the flag must stay
                // down so the next genuine user switch isn't swallowed.
                let launchModel = params.model
                suppressedModelObservers = settings.lastModel != params.model ? [.model] : []
                for form in forms.all {
                    form.applyDefaults(settings: settings, library: loraLibrary)
                }
                try? IdeogramPromptConfig.seedIfNeeded()
                try? ScenarioPromptConfig.seedIfNeeded()
                try? ScenarioExamplePrompts.seedIfNeeded()
                if settings.outputDir.isEmpty || needsModelsStep {
                    showingOutputDirPrompt = true
                }
                #if DEBUG
                    // `-showFirstRunPrompt YES` replays the first-run sheet (it lands in the
                    // arguments domain of `UserDefaults.standard`).
                    if UserDefaults.standard.bool(forKey: "showFirstRunPrompt") {
                        showingOutputDirPrompt = true
                    }
                #endif
                // "Use this model" pressed while this window was closed.
                if let request = router.pendingUse {
                    router.pendingUse = nil
                    applyUseAtLaunch(request, launchModel: launchModel)
                }
                previewProfileID = profiles.activeProfileID
                if !settings.outputDir.isEmpty {
                    startPreviewRestore()
                    gallery.scan(outputDir: settings.outputDir)
                }
                gallery.lockedPaths = forms.lockedSourcePaths
                Task { @MainActor in
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            }
            .onAppear { backendModels.attach(settings) }
            .onChange(of: settings.comfyURL) { _, _ in backendModels.restart() }
            .onChange(of: settings.comfyBackendEnabled) { _, _ in backendModels.restart() }
            .onChange(of: settings.openAIBaseURL) { _, _ in backendModels.restart() }
            .onChange(of: settings.llmBackend) { _, _ in backendModels.restart() }
            .task(id: queues.isAnyRunning) { backendModels.localRunInFlight = queues.isAnyRunning }
            .onChange(of: loraLibrary.allDefaultLoras) { old, updated in
                forms.followLibraryDefaults(from: old, to: updated)
            }
            .onChange(of: loraLibrary.library) { old, updated in
                forms.followMovedLoras(LoraLibraryStore.movedPaths(from: old, to: updated))
            }
            // A profile switch tears this view down while the outgoing profile
            // is still active, so the unsaved form drafts are kept with it.
            .onDisappear { generateAction.saveContentDrafts() }
    }

    var body: some View {
        bodyBase
            // One handler for every family's landings: a new run selects its first
            // image, and landings that arrive together cost one gallery scan.
            .onChange(of: queues.landings) { old, new in
                let outcome = LandingDiff.compare(old: old, new: new)
                if let path = outcome.selectPath {
                    pendingSelectPath = path
                }
                if outcome.landed {
                    gallery.scheduleScan(outputDir: settings.outputDir)
                }
            }
            .onChange(of: gallery.items) { _, newItems in
                guard let path = pendingSelectPath,
                      let item = newItems.first(where: { $0.path == path }) else { return }
                selectedGalleryItem = item
                pendingSelectPath = nil
            }
            .onChange(of: gallery.isScanning) { wasScanning, isScanning in
                if wasScanning, !isScanning {
                    finishPreviewRestore()
                }
            }
            .onChange(of: selectedGalleryItem?.path) { _, path in
                storePreviewedPath(path)
            }
            // Profile and LoRA-library saves also happen from this window, so a
            // failure must show here, not only in Settings (HIG-W4-16). One alert
            // for every store, so a full disk doesn't stack them (HIG-W4-15).
            .errorAlert(saveFailures.alert) { saveFailures.dismiss($0) }
    }

    private var saveFailures: AppSaveFailures {
        AppSaveFailures(settings: settings, loraLibrary: loraLibrary, histories: queues.histories)
    }

    /// Params, a fixed column, then the preview and gallery in a system split view
    /// (HIG-W1-01): its divider drags, resizes from VoiceOver, and keeps its width.
    private var paneRow: some View {
        HStack(spacing: 0) {
            if paramsVisible {
                paramsPane

                // Static separator: the params panel is a fixed width.
                Divider()
                    .padding(.vertical, 3)
            }

            HSplitView {
                previewPane
                galleryPane
            }
        }
        // The panes' own floor. With the queue up, the window widens rather than
        // hide the params; otherwise the window narrows past them.
        .frame(
            minWidth: PaneLayout.rowFrameMinWidth(
                paramsVisible: paramsVisible, queueOpen: showingQueue, screenWidth: screenWidth
            ),
            maxWidth: .infinity,
            maxHeight: .infinity
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
    }

    private var mainContent: some View {
        ZStack {
            VStack(spacing: 0) {
                ToolchainBanner()
                MissingLibraryBanner()
                SaveFailureBanner(failures: saveFailures)
                SupportNudgeBanner()
                paneRow
            }
            // On the stack the banners are in, so the queue runs the window's full
            // height beside them. Banners above a stack that held the inspector would
            // span the window and cover the queue's header (its Stop All and Stop).
            .inspector(isPresented: $showingQueue) {
                queueInspector
                    .inspectorColumnWidth(
                        min: PaneLayout.inspectorMin,
                        ideal: PaneLayout.inspectorIdealWidth(params: paramsVisible, screenWidth: screenWidth),
                        max: 520
                    )
            }
            // While the viewer or Compare covers the window, VoiceOver stays in it,
            // as it would in a sheet.
            .accessibilityHidden(isOverlayShowing)

            if let img = fullSizeImage {
                let cullItem = fullSizeCullItem
                FullSizeImageView(
                    image: img,
                    imagePath: fullSizePath,
                    imageDescription: fullSizeDescription,
                    info: cullItem.map { ImageMetadataInfo(galleryItem: $0) } ?? fullSizeInfo,
                    onDismiss: { closeFullSize() },
                    hasPrev: galleryNavInfo.hasPrev,
                    hasNext: galleryNavInfo.hasNext,
                    onNavigatePrev: { navigateGallery(-1) },
                    onNavigateNext: { navigateGallery(+1) },
                    flag: cullItem?.flag,
                    rating: cullItem?.rating ?? 0,
                    onFlag: cullItem == nil ? nil : { flag in cullFullSize(flag: flag) },
                    onRating: cullItem == nil ? nil : { rating in cullFullSize(rating: rating) }
                )
                .transition(.opacity)
                .zIndex(1)
            }

            if let select = compareSelectItem, let candidate = compareCandidateItem {
                let siblings = GalleryCull.siblings(of: select, in: gallery.items, family: params.modelFamily, order: gallerySort)
                CompareView(
                    selectItem: select,
                    candidateItem: candidate,
                    descriptions: (
                        ImageMetadataInfo(galleryItem: select).imageDescription,
                        ImageMetadataInfo(galleryItem: candidate).imageDescription
                    ),
                    // Nil for a candidate from another folder (two selected across folders).
                    candidatePosition: siblings.firstIndex { $0.id == candidate.id }.map { $0 + 1 },
                    candidateCount: siblings.count,
                    onDismiss: { withAnimation(.easeInOut(duration: 0.2)) { comparePair = nil } },
                    onCycleCandidate: { delta in cycleCompareCandidate(delta) },
                    onSwap: { comparePair = comparePair?.swapped },
                    onFlagCandidate: { flag in compareFlagCandidate(flag) },
                    onRateCandidate: { rating in compareRateCandidate(rating) }
                )
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .toolbar(id: "main") { mainToolbar }
        // The scene keeps its name for the Window menu and Mission Control; the
        // toolbar needs the width (HIG-W1-17).
        .toolbar(removing: .title)
        // The viewer and Compare are the whole screen while up: no toolbar to slide
        // down on a mouse-to-top, and no window chrome over the images. Compare's
        // own top row is its toolbar (HIG-W3-09).
        .toolbar(isOverlayShowing ? .hidden : .automatic, for: .windowToolbar)
        .background {
            WindowAccessor { window in
                viewerFullScreen.attach(to: window)
                windowSheets.attach(to: window)
                windowFrame.attach(to: window)
            }
        }
        // One value for both overlays, so a hand-off from one to the other keeps
        // the window full screen instead of leaving and entering again.
        .onChange(of: isOverlayShowing) { _, showing in
            viewerFullScreen.setActive(showing)
            // Compare also stops showing when one of its images leaves the gallery.
            // Its pair goes with it: left set, it disables the viewer and Esc, and
            // would bring Compare back if the image returned.
            if !showing {
                comparePair = nil
            }
            AccessibilityNotification.LayoutChanged().post()
        }
        .onChange(of: showingQueue) { _, showing in
            queueFocusRequest = showing
            if showing {
                // The inspector grows the window rightward, past the screen's edge.
                _ = Task { await windowFrame.keepOnScreenOnceSettled() }
            }
            if !showing {
                queueFamily = nil
            }
        }
        .modifier(ProfileActionPresenter(action: $profileAction))
        .confirmationDialog("Remove finished jobs?", isPresented: $confirmingRemoveFinished, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { queues.removeFinishedJobs() }
        } message: {
            Text("Every model's completed, failed, and cancelled jobs leave the queue. Saved images stay in the gallery.")
        }
        // The Dock menu, the menu bar with this window closed, or a notification
        // asked for the queue or an image. The queue opens beside a sheet already
        // up, which keeps the keyboard; the viewer and Compare close for it.
        .onChange(of: requests.pending, initial: true) { _, request in
            guard let request else { return }
            requests.pending = nil
            switch request {
            case let .image(path):
                showImage(at: path)
            case .queue:
                closeOverlays()
                showingQueue = true
            case let .familyQueue(family):
                closeOverlays()
                queueFamily = family
                showingQueue = true
            }
        }
        .sheet(item: $upscaleTarget) { target in
            UpscaleSheet(
                sources: target.sources,
                settings: settings,
                onConfirm: { jobs in
                    upscaleTarget = nil
                    startUpscale(jobs)
                },
                onCancel: { upscaleTarget = nil }
            )
        }
        .onChange(of: selectedGalleryItem?.id) { _, id in
            guard let id, let item = gallery.items.first(where: { $0.id == id }) else {
                if selectedGalleryItem == nil {
                    restoreActiveJobPreview()
                }
                return
            }
            previewState = .galleryItem(item)
            // The viewer follows the selection, and so does a viewer still opening.
            if fullSizeImage != nil || fullSizeLoadTask != nil {
                openFullSize(item)
            }
        }
        .onChange(of: gallery.items.map(\.id)) { _, ids in
            // If the previewed item is deleted out from under us (e.g. shift+delete
            // the last image in a group), drop back to the idle/active-job state
            // instead of leaving the detail pane spinning on a missing file.
            guard case let .galleryItem(item) = previewState, !ids.contains(item.id) else { return }
            // The gallery may already have selected a listed image (after a move, an
            // image at its new path): that one takes the preview over.
            if let selected = selectedGalleryItem, ids.contains(selected.id) {
                return
            }
            selectedGalleryItem = nil
            restoreActiveJobPreview()
        }
        .focusedSceneValue(\.mainWindow, mainWindowActions)
        .focusedSceneValue(\.modelSwitch, modelSwitchMenu)
        .focusedSceneValue(\.scenarioGenerator, scenarioGenerator)
        .environment(\.scenarioGenerator, scenarioGenerator)
        // Its Use and Queue act on the family it opened for.
        .onChange(of: params.modelFamily) { scenarioPanel.close() }
        // Closing the window (or a profile switch) takes its form away: the panel
        // closes too, which frees Gemma.
        .onDisappear { scenarioPanel.close() }
        .environment(\.queueFocusRequest, $queueFocusRequest)
    }

    /// One Liquid Glass toolbar holds the window's controls (HIG-W3-01): the params toggle
    /// and model leading, Generate and the pills centred, the queue last, beside the
    /// inspector it opens. Every item has an id; the leading pair and Generate stay put,
    /// the rest can be customized (HIG-W3-07).
    /// Settings (⌘,) and Support (the app menu) have no toolbar item (HIG-W3-04, HIG-W3-05).
    @ToolbarContentBuilder
    private var mainToolbar: some CustomizableToolbarContent {
        // Two groups: the builder takes at most ten items per block.
        leadingToolbarItems
        trailingToolbarItems
    }

    @ToolbarContentBuilder
    private var leadingToolbarItems: some CustomizableToolbarContent {
        ToolbarItem(id: "params", placement: .navigation) {
            // The title says what a click does, as the View menu's does (HIG-W1-16).
            Button { toggleParams() } label: {
                Label(paramsVisible ? "Hide Parameters" : "Show Parameters", systemImage: "slider.horizontal.3")
            }
            .disabled(!canToggleParams)
            .help(paramsVisible
                ? "Hide the parameters (\(KeyboardShortcutCatalog.toggleParams.symbols))"
                : "Show the parameters (\(KeyboardShortcutCatalog.toggleParams.symbols))")
            // Its own glass, apart from the model's controls: the toolbar draws neighbouring
            // navigation items in one shared capsule, and a spacer doesn't split a custom view's.
            .buttonStyle(.glass)
            // Round, as the toolbar's other icon-only items are.
            .buttonBorderShape(.circle)
        }
        .sharedBackgroundVisibility(.hidden)
        .customizationBehavior(.disabled)

        // The controls that sat in the old control bar wait while an overlay covers
        // the window, as Generate ▸ Generate does. Both overlays hide the toolbar;
        // this covers the frame before it goes.
        ToolbarItem(id: "model", placement: .navigation) {
            headerModelButton
                .disabled(isOverlayShowing)
        }
        .customizationBehavior(.disabled)

        // Centred: the window's main action. Generate and its batch chevron are one item,
        // so the centred group's spacing, which shifts with the pills beside it, never
        // pulls them apart.
        ToolbarItem(id: "generate", placement: .principal) {
            HStack(spacing: 6) {
                GenerateToolbarButton(
                    title: GenerateTitle.current(isAnyRunning: queues.isAnyRunning),
                    isEnabled: canGenerate,
                    blockMessage: generateBlock?.message
                ) { generate() }
                // Always there, disabled while a seed is fixed: the batch sizes make random
                // seeds. Showing and hiding it changed the item's width, and the toolbar
                // could leave Generate squeezed to a truncated title when it came back.
                GenerateBatchMenu(
                    counts: BatchSizes.counts(
                        preset: settings.batchShortcutPreset, custom: settings.batchShortcutCustomCount
                    ),
                    shortcutCount: settings.batchShortcutCount,
                    isEnabled: canGenerate,
                    seedIsRandom: forms.active.map { SeedValue.isRandom($0.seed) } ?? false
                ) { generate(count: $0) }
            }
            .disabled(isOverlayShowing)
        }
        // Each control draws its own glass, not the toolbar's shared capsule. The toolbar
        // draws a disabled Generate plain and merges it with its neighbour; enabling it then
        // split the capsule in an animation drawn in the system's default tint, a blue flash.
        .sharedBackgroundVisibility(.hidden)
        .customizationBehavior(.disabled)

        // The toolbar merges neighbouring items into one glass capsule. A spacer before
        // each pill keeps it apart from the chevron and from the other pills.
        // Added only while a seed is fixed, so it leaves no empty capsule.
        if seedIsFixed {
            ToolbarSpacer(.fixed, placement: .principal)
            ToolbarItem(id: "seed", placement: .principal) {
                fixedSeedPill
                    .disabled(isOverlayShowing)
            }
        }

        if ComfyResidencyPill.isShowing(runsOnComfy: runsOnComfy, backendModels: backendModels) {
            ToolbarSpacer(.fixed, placement: .principal)
            ToolbarItem(id: "comfyResidency", placement: .principal) {
                ComfyResidencyPill(runsOnComfy: runsOnComfy, compact: pillsAreCompact)
                    .disabled(isOverlayShowing)
            }
        }

        if LMStudioResidencyPill.isShowing(settings: settings, backendModels: backendModels) {
            ToolbarSpacer(.fixed, placement: .principal)
            ToolbarItem(id: "lmResidency", placement: .principal) {
                LMStudioResidencyPill(compact: pillsAreCompact)
                    .disabled(isOverlayShowing)
            }
        }
    }

    @ToolbarContentBuilder
    private var trailingToolbarItems: some CustomizableToolbarContent {
        // Debug builds carry the in-repo MARKETING_VERSION, which trails the
        // latest tag, so the badge would always show. Release builds get the tag
        // version injected by CI, so this only nags when genuinely behind.
        #if !DEBUG
            if updates.isUpdateAvailable {
                ToolbarItem(id: "update", placement: .primaryAction) {
                    // Monochrome, with a badge: the toolbar's one tint is Generate's (HIG-W3-05).
                    Button {
                        if let url = updates.releaseURL {
                            openURL(url)
                        }
                    } label: {
                        Label("Update Available", systemImage: "arrow.down")
                    }
                    .badge(1)
                    .help("A new release (\(updates.latestVersion ?? "")) is available — click to view it on GitHub")
                }
            }
        #endif

        ToolbarItem(id: "notepad", placement: .primaryAction) {
            Button { openWindow(id: NotepadView.windowID) } label: {
                Label("Notepad", systemImage: "note.text")
            }
            .help("Open the notepad for reusable prompt notes (\(KeyboardShortcutCatalog.showNotepad.symbols))")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(id: "profile", placement: .primaryAction) {
            ProfileMenu(
                onAction: { profileAction = $0 },
                onShowQueue: { showingQueue = true }
            )
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        // Last, beside the inspector it opens.
        ToolbarItem(id: "queue", placement: .primaryAction) {
            Button { showingQueue.toggle() } label: {
                queueStatusLabel
            }
            .help(queues.isAnyRunning
                ? "Generating — click to view queue (\(KeyboardShortcutCatalog.toggleQueue.symbols))"
                : "Show queue (\(KeyboardShortcutCatalog.toggleQueue.symbols))")
            .disabled(isOverlayShowing)
        }
    }

    private var pillsAreCompact: Bool {
        windowWidth < Self.pillLabelsMinWindowWidth
    }

    /// The selected model runs on ComfyUI: its residency pill shows only then.
    private var runsOnComfy: Bool {
        settings.runsOnComfy(currentSelection.variant)
    }

    /// The upscaler whose queue the inspector shows instead of the picked family's: the
    /// one the preview shows a job of, else the one running. An upscaler is never the
    /// picked family, so without this its jobs wouldn't surface in the drawer.
    private var shownUpscaler: ModelFamily? {
        if case .activeSeedVR2Job = previewState {
            return .seedvr2
        }
        if case .activeKandinskyJob = previewState {
            return .kandinsky
        }
        if families.seedVR2.isRunning {
            return .seedvr2
        }
        return families.kandinsky.isRunning ? .kandinsky : nil
    }

    private var queueInspector: some View {
        // Show the queue for the active model family. Each family has its own
        // store, so the drawer follows the picker (or a notification's family).
        Group {
            switch queueFamily ?? shownUpscaler ?? params.modelFamily {
            case .ideogram4:
                FamilyQueueDrawerView(families.ideogram4, selectedJob: previewSelection(Ideogram4RunnerSpec.self))
            case .krea2:
                FamilyQueueDrawerView(families.krea2, selectedJob: previewSelection(Krea2RunnerSpec.self))
            case .qwen21:
                FamilyQueueDrawerView(families.qwen21, selectedJob: previewSelection(Qwen21RunnerSpec.self))
            case .zimage:
                FamilyQueueDrawerView(families.zimage, selectedJob: previewSelection(ZImageRunnerSpec.self))
            case .seedvr2:
                FamilyQueueDrawerView(
                    families.seedVR2, selectedJobWithoutDuplicate: previewSelection(SeedVR2RunnerSpec.self)
                )
            case .kandinsky:
                FamilyQueueDrawerView(
                    families.kandinsky, selectedJobWithoutDuplicate: previewSelection(KandinskyRunnerSpec.self)
                )
            case .flux:
                FamilyQueueDrawerView(families.flux, selectedJob: previewSelection(FluxRunnerSpec.self))
            }
        }
        // The panes' background, not the inspector's darker default.
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(settings)
        .environment(coordinator)
    }

    // MARK: - Generate

    private var canGenerate: Bool {
        forms.active != nil && generateBlock == nil
    }

    /// Why Generate can't run now, or nil when it can (HIG-W5-12). Generate
    /// waits rather than queue a job that fails: with the library or Python
    /// missing (as the banners say), or a folder name the folder field
    /// refuses (HIG-W6-24). A ComfyUI run needs no local Python.
    private var generateBlock: GenerateBlock? {
        generateBlock(formContentGiven: false)
    }

    /// The full-size viewer or Compare is up, covering the window. Compare counts
    /// only while both its images resolve, as that is when it draws.
    private var isOverlayShowing: Bool {
        fullSizeImage != nil || (compareSelectItem != nil && compareCandidateItem != nil)
    }

    /// Whether the active model family has a fixed (non-random) seed set.
    private var seedIsFixed: Bool {
        forms.active.map { !SeedValue.isRandom($0.seed) } ?? false
    }

    /// The toolbar's pill while a fixed seed is set; its ✕ sets every family's seed
    /// back to random. The toolbar item's glass is its capsule.
    @ViewBuilder
    private var fixedSeedPill: some View {
        if seedIsFixed {
            HStack(spacing: 4) {
                Image(systemName: "lock.fill").font(.caption2)
                    .accessibilityHidden(true)
                Text("Fixed Seed").font(.caption)
                Button {
                    forms.clearFixedSeeds()
                } label: {
                    Image(systemName: Symbol.clear).font(.caption2)
                }
                // Compact so the target stays inside the pill.
                .buttonStyle(.iconButtonCompact)
                .iconLabel("Clear Fixed Seed", help: "Clear the fixed seed (return to random)")
            }
            .padding(.horizontal, 6)
            .foregroundStyle(.secondary)
            .help("A fixed seed is set — every generation reuses it.")
        }
    }

    /// Idle, the queue's icon alone. Running, the progress readout, held at the widest
    /// readout's width so the toolbar doesn't shift as the count changes.
    @ViewBuilder
    private var queueStatusLabel: some View {
        if let running = queues.runningQueue {
            ZStack {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    ZStack {
                        Text("99/99 images")
                        Text("\(99) images left")
                    }
                    .monospacedDigit()
                }
                .hidden()

                queueProgress(running.activeJob, imagesLeft: families.imagesLeft)
            }
        } else {
            Label("Queue", systemImage: "list.bullet")
        }
    }

    // MARK: - Gallery navigation

    /// The gallery image the viewer shows, found by its file: its flag and rating
    /// are what the viewer's pill, keys and menu change. Not the gallery's
    /// selection, which a queue job's image opened in the viewer isn't. Nil for an
    /// image the gallery doesn't hold. Read from the store so its flag and rating
    /// are current.
    private var fullSizeCullItem: GalleryItem? {
        GalleryCull.shownItem(at: fullSizePath, in: gallery.items)
    }

    /// The Compare overlay's two images, resolved fresh from the store so their
    /// flag/rating badges stay current. Both are nil when Compare isn't active.
    private var compareSelectItem: GalleryItem? {
        guard let id = comparePair?.selectId else { return nil }
        return gallery.items.first { $0.id == id }
    }

    private var compareCandidateItem: GalleryItem? {
        guard let id = comparePair?.candidateId else { return nil }
        return gallery.items.first { $0.id == id }
    }

    private var galleryNavInfo: (hasPrev: Bool, hasNext: Bool) {
        guard let item = selectedGalleryItem else { return (false, false) }
        return GalleryCull.edges(of: item, in: gallery.items, family: params.modelFamily, order: gallerySort)
    }

    private var previewKey: String? {
        previewProfileID.map { PreviewRestore.key(profileID: $0) }
    }

    /// Asks the launch scan for the image this profile last previewed. A notification
    /// click that lands first replaces the request.
    private func startPreviewRestore() {
        guard let previewKey, let stored = UserDefaults.standard.string(forKey: previewKey) else { return }
        pendingSelectPath = stored
        restoringPreview = true
    }

    /// The first scan is in: select the image, or forget it if it has gone. Selected
    /// here as well as by the items' change, which doesn't fire when a profile switch
    /// scans the same folder to the same list.
    private func finishPreviewRestore() {
        guard restoringPreview, let previewKey else { return }
        restoringPreview = false
        let stored = UserDefaults.standard.string(forKey: previewKey)
        let scanned = Set(gallery.items.map(\.path))
        let available = FileManager.default.fileExists(atPath: settings.outputDir)
        switch PreviewRestore.outcome(stored: stored, scannedPaths: scanned, libraryAvailable: available) {
        case .none, .keep:
            break
        case let .select(path):
            if pendingSelectPath == path, let item = gallery.items.first(where: { $0.path == path }) {
                selectedGalleryItem = item
                pendingSelectPath = nil
            }
        case .drop:
            UserDefaults.standard.removeObject(forKey: previewKey)
            if pendingSelectPath == stored {
                pendingSelectPath = nil
            }
        }
    }

    private func storePreviewedPath(_ path: String?) {
        guard let previewKey else { return }
        if let path {
            UserDefaults.standard.set(path, forKey: previewKey)
        } else {
            UserDefaults.standard.removeObject(forKey: previewKey)
        }
    }

    /// Selects the image a notification click names, once the gallery lists it:
    /// a window that just opened may not have scanned the library yet. The
    /// newest click wins over an earlier one still waiting. Compare closes, so
    /// it doesn't cover the image. The preview, and the viewer if it is up,
    /// show the image even when it was already selected behind a job's image.
    private func showImage(at path: String) {
        pendingSelectPath = nil
        comparePair = nil
        if let item = gallery.items.first(where: { $0.path == path }) {
            selectedGalleryItem = item
            previewState = .galleryItem(item)
            if fullSizeImage != nil || fullSizeLoadTask != nil {
                openFullSize(item)
            }
        } else {
            pendingSelectPath = path
        }
    }

    /// "3/10 images" while a batch job runs, else the images every queue has still
    /// to make, as the Dock menu counts them (HIG-W5-16). The circle fills with the
    /// batch's images, else the job's steps (HIG-W5-01).
    private func queueProgress(_ job: (any GeneratedJob)?, imagesLeft: Int) -> some View {
        HStack(spacing: 6) {
            Group {
                if let job, job.seeds.count > 1 {
                    ProgressView(value: Double(job.completedSeedsInBatch), total: Double(job.seeds.count))
                } else if let job, job.isDenoising, job.totalSteps > 0 {
                    ProgressView(value: Double(job.currentStep), total: Double(job.totalSteps))
                } else {
                    ProgressView()
                }
            }
            .progressViewStyle(.circular)
            .controlSize(.small)
            Group {
                if let job, job.seeds.count > 1 {
                    Text("\(job.completedSeedsInBatch)/\(job.seeds.count) images")
                } else if imagesLeft > 0 {
                    Text("\(imagesLeft) images left")
                } else {
                    // The last image is in; the job is saving. The Dock menu says the same.
                    Text("Generating")
                }
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    /// A queue drawer's selection: the previewed job when it belongs to that
    /// drawer's family. Choosing a row previews it.
    private func previewSelection<Spec: JobRunnerSpec>(_: Spec.Type) -> Binding<Spec.Job?> {
        Binding(
            get: { previewState.previewedJob as? Spec.Job },
            set: { job in
                if let job {
                    previewState = Spec.preview(job)
                }
            }
        )
    }

    /// Routes images to the active family's source-image input: the img2img
    /// image (FLUX.2, Krea 2, Z-Image), which takes the first, or the edit-reference
    /// list (Flux edit mode, FLUX 3, Qwen-Image 2.1), which takes them all in order.
    /// `input` is what ``sourceImageAction`` chose, so a model with no such input
    /// never gets here. A reference turns Edit mode on, as it does for Qwen. Paths go
    /// through `settings.adoptSourceImage(_:)` like the panels' own drop handlers.
    private func useInImg2Img(_ paths: [String], as input: SourceImageInput) {
        guard let first = paths.first else { return }
        switch params.modelFamily {
        case .flux:
            if input == .editReference {
                params.isEditMode = true
                EditImageListView.appendAdopted(paths, to: &params.editImagePaths, maxCount: nil) {
                    settings.adoptSourceImage($0)
                }
            } else {
                params.adoptImg2ImgSource(first, settings: settings)
            }
        case .krea2:
            krea2Params.adoptImg2ImgSource(first, settings: settings)
        case .zimage:
            zimageParams.adoptImg2ImgSource(first, settings: settings)
        case .qwen21:
            // Qwen has no img2img: the images become the next edit references.
            qwen21Params.isEditMode = true
            let before = qwen21Params.editImagePaths
            let leftOut = EditImageListView.appendAdopted(
                paths, to: &qwen21Params.editImagePaths, maxCount: Qwen21Job.maxReferences
            ) { settings.adoptSourceImage($0) }
            // The list says "x of y added" for its own adds; this one comes from outside it.
            qwen21Params.editReferenceOverflow = EditReferenceOverflow(
                before: before, after: qwen21Params.editImagePaths, offered: paths.count, leftOut: leftOut
            )
        case .ideogram4, .seedvr2, .kandinsky:
            break
        }
    }

    /// Puts a new group's name on the active family's board.
    private func setActiveBoard(_ name: String) {
        forms.active?.board = name
    }

    /// Aligns the non-Flux params form to `m` — Ideogram/Krea 2/Z-Image LoRAs and,
    /// for Z-Image, the Turbo-vs-base variant. Returns true when `m` belongs to one
    /// of those families and the caller should stop; false for Flux and `custom`.
    private func adoptFamilyForm(_ m: FluxModelVariant) -> Bool {
        if m.isIdeogram4 {
            ideogramParams.loras = loraLibrary.defaultLoras(for: .ideogram4)
            return true
        }
        if m.isKrea2 {
            // Restore the last-used Krea 2 LoRAs (mirrors `applyDefaults`), falling
            // back to defaults only when none were saved. Wiping straight to
            // defaults here dropped the remembered stack the moment the user
            // re-selected Krea 2 in the picker.
            let saved = settings.lastForms.krea2?.loras ?? []
            krea2Params.loras = saved.isEmpty
                ? loraLibrary.defaultLoras(for: .krea2)
                : saved
            return true
        }
        if m.isZImage {
            // Realign the shared Z-Image form to the picked variant (Turbo vs base)
            // — swaps step/guidance defaults only when untouched — and restore the
            // last-used LoRAs, falling back to defaults when none were saved.
            zimageParams.adoptVariant(m, settings: settings)
            let saved = settings.lastForms.zimage?.loras ?? []
            zimageParams.loras = saved.isEmpty
                ? loraLibrary.defaultLoras(for: .zimage)
                : saved
            return true
        }
        if m.isQwen21 {
            let saved = settings.lastForms.qwen21?.loras ?? []
            qwen21Params.loras = saved.isEmpty ? loraLibrary.defaultLoras(for: .qwen21) : saved
            return true
        }
        return false
    }

    /// What a switch of the model picker to `m` resets: the family form for a non-Flux
    /// model, else `m`'s Flux defaults. A custom checkpoint keeps the form as it is.
    private func resetForm(for m: FluxModelVariant) {
        // Also here: a launch-time Use request calls this when the model handler may not fire.
        params.retune(settings: settings)
        if adoptFamilyForm(m) {
            return
        }
        guard m != .custom else {
            // A custom checkpoint keeps the form, but not an image its target can't use.
            params.dropUnusableImg2ImgSource()
            return
        }
        let d = settings.resolvedDefaults(for: m)
        params.quantize = d.quantize
        params.lowRam = d.lowRam
        params.negativePrompt = ""
        params.width = d.width
        params.height = d.height
        params.loras = loraLibrary.defaultLoras(for: .flux)
        params.isEditMode = false
        params.editImagePaths = []
        params.dropUnusableImg2ImgSource()
    }

    /// Applies "Use this model" as a pick from the picker menu. A model switch sets the
    /// precision in the `params.model` handler, after its reset; `onChange` runs on the next
    /// update, so setting it here would be overwritten.
    private func applyUse(_ request: ModelManagerRouter.UseRequest) {
        let busy = coordinator.activeFamily != nil
        switch ModelManagerRouter.outcome(of: request, currentModel: params.model, busy: busy) {
        case .ignore:
            break
        case .setQuantize:
            unifiedQuantize.wrappedValue = request.quantize
        case .setCustom:
            if let custom = request.custom {
                params.customModelRepo = custom.repo
                params.customBaseModel = custom.loadsAs
            }
        case .switchModel:
            if let custom = request.custom {
                switchToCustom(custom)
            } else {
                pendingUseQuantize = request.quantize
                params.model = request.model
            }
        }
    }

    /// Picks a custom checkpoint. The `params.model` handler resets nothing for `.custom`, and
    /// the `customBaseModel` handler runs only when the target changes, so the target's family
    /// form is adopted here (adopting it again from the handler changes nothing).
    private func switchToCustom(_ custom: ModelManagerRouter.CustomCheckpoint) {
        params.customModelRepo = custom.repo
        params.customBaseModel = custom.loadsAs
        params.model = .custom
        params.retune(settings: settings)
        _ = adoptFamilyForm(custom.loadsAs)
        params.dropUnusableImg2ImgSource()
    }

    /// Opens the Models window at the main window's model.
    private func showModels() {
        router.show(ModelManagerRouter.item(for: params.model), open: openWindow)
    }

    /// Applies a "Use this model" request on top of the launch restore, when the request
    /// opened this window. The `params.model` handler compares against `launchModel`, so it
    /// may not fire at all: reset the form here, and arm it to skip its reset if it does fire.
    private func applyUseAtLaunch(_ request: ModelManagerRouter.UseRequest, launchModel: FluxModelVariant) {
        let busy = coordinator.activeFamily != nil
        switch ModelManagerRouter.outcome(of: request, currentModel: params.model, busy: busy) {
        case .ignore:
            return
        case .setQuantize:
            break
        case .setCustom, .switchModel:
            if let custom = request.custom {
                // The handlers fire on the next update; this applies the switch itself.
                suppressedModelObservers = launchModel != .custom ? [.model] : []
                switchToCustom(custom)
                rememberSelectedModel()
                return
            }
            suppressedModelObservers = launchModel != request.model ? [.model] : []
            params.model = request.model
            resetForm(for: request.model)
            rememberSelectedModel()
        }
        unifiedQuantize.wrappedValue = request.quantize
    }

    /// Relaunch opens on the model picked last, not the one last generated with: saved on
    /// every switch, a replay's included, as the picker shows it. A launch-time Use request
    /// saves it itself, since the model handler may not fire for it.
    private func rememberSelectedModel() {
        settings.lastModel = params.model
        if params.model == .custom {
            settings.lastCustomModelRepo = params.customModelRepo
            settings.lastCustomBaseModel = params.customBaseModel
        }
    }

    /// Loads the image's bounding boxes (and dimensions) into the live Ideogram
    /// form and opens the box-overlay editor over the image. Prompt fields, seed,
    /// and preset are left untouched so the user can adjust boxes in isolation.
    private func editBoxesOverImage(_ meta: Ideogram4Metadata, image: NSImage) {
        params.model = .ideogram4
        ideogramParams.caption.compositionalDeconstruction.elements =
            meta.caption.compositionalDeconstruction.elements
        ideogramParams.width = meta.width
        ideogramParams.height = meta.height
        boxOverlay = BoxOverlayContext(image: image, width: meta.width, height: meta.height)
    }

    private func boxOverlaySheet(_ ctx: BoxOverlayContext) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Adjust Boxes")
                    .font(.headline)
                Spacer()
                // Edits apply as they're made, so the one button closes (HIG-W4-08).
                Button("Close") { boxOverlay = nil }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }

            BBoxEditorView(
                elements: Bindable(ideogramParams).caption.compositionalDeconstruction.elements,
                outputWidth: ctx.width,
                outputHeight: ctx.height,
                isExpanded: true,
                backgroundImage: ctx.image,
                cameraStyle: Bindable(ideogramParams).caption.styleDescription
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 940, height: 600)
    }

    private func clearPreview() {
        selectedGalleryItem = nil
        restoreActiveJobPreview()
    }

    private func restoreActiveJobPreview() {
        previewState = queues.activePreview
    }

    // MARK: - Upscale

    /// Opens the Upscale sheet for `paths`, resolving each image's board from its
    /// gallery folder. Multiple paths (a gallery multi-selection) share one setup.
    private func promptUpscale(paths: [String]) {
        let sources = paths.map { UpscaleSheet.Source(path: $0, board: boardForPath($0)) }
        guard !sources.isEmpty else { return }
        upscaleTarget = UpscaleTarget(sources: sources)
    }

    /// Enqueues one or more upscale jobs and starts the runner (gate-serialized against
    /// the generative families), flipping the preview to the first active upscale when
    /// idle. Batch jobs queue behind it and run one at a time.
    private func startUpscale(_ jobs: UpscaleSheet.Jobs) {
        switch jobs {
        case let .seedVR2(jobs): startUpscale(jobs, on: families.seedVR2)
        case let .kandinsky(jobs): startUpscale(jobs, on: families.kandinsky)
        }
    }

    private func startUpscale<Spec: JobRunnerSpec>(_ jobs: [Spec.Job], on family: FamilyQueue<Spec>) {
        guard !jobs.isEmpty else { return }
        if !queues.isAnyRunning {
            // Free any warm generative model before the upscale spawns its own process
            // (holding both risks OOM). When not idle, the hand-off ejects it.
            driverController.eject(reason: "model_switch")
        }
        if queues.enqueue(jobs, on: family), let first = jobs.first {
            selectedGalleryItem = nil
            previewState = Spec.preview(first)
        }
    }

    /// Derives the board (gallery subfolder) an image lives in from its path, so the
    /// upscaled result lands next to its source. Matches `buildOutputPath`'s
    /// `outputDir/board` layout; anything deeper or outside falls back to "Default".
    private func boardForPath(_ path: String) -> String {
        let outDir = URL(fileURLWithPath: settings.outputDir).standardizedFileURL.path
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL
        if parent.path == outDir {
            return "Default"
        }
        if parent.deletingLastPathComponent().path == outDir {
            return parent.lastPathComponent
        }
        return "Default"
    }

    /// Shows `item` in the full-size viewer once it has loaded: opening it from
    /// the gallery or the menu, or following the selection while it is up.
    private func openFullSize(_ item: GalleryItem) {
        fullSizeLoadTask?.cancel()
        let url = item.url
        fullSizeLoadTask = Task {
            let img = await Task.detached(priority: .userInitiated) { NSImage(contentsOf: url) }.value
            guard !Task.isCancelled else { return }
            fullSizeLoadTask = nil
            // Compare, opened meanwhile, would cover the viewer.
            guard selectedGalleryItem?.id == item.id, comparePair == nil, let img else { return }
            let info = ImageMetadataInfo(galleryItem: item)
            fullSizeDescription = info.imageDescription
            fullSizeInfo = info
            fullSizePath = item.path
            if fullSizeImage == nil {
                withAnimation(.easeInOut(duration: 0.2)) { fullSizeImage = img }
            } else {
                fullSizeImage = img
            }
        }
    }

    private func closeFullSize() {
        fullSizeLoadTask?.cancel()
        fullSizeLoadTask = nil
        withAnimation(.easeInOut(duration: 0.2)) { fullSizeImage = nil }
        fullSizePath = nil
        fullSizeInfo = nil
    }

    /// Closes the viewer and Compare, which would cover the queue inspector.
    private func closeOverlays() {
        if fullSizeImage != nil || fullSizeLoadTask != nil {
            closeFullSize()
        }
        comparePair = nil
    }

    private func navigateGallery(_ delta: Int) {
        guard let current = selectedGalleryItem,
              let next = GalleryCull.step(
                  from: current, by: delta, in: gallery.items, family: params.modelFamily, order: gallerySort
              ) else { return }
        selectedGalleryItem = next
    }

    // MARK: - Full-size culling

    private func cullFullSize(flag: PickFlag?) {
        guard let item = fullSizeCullItem else { return }
        gallery.setFlag(GalleryCull.toggled(item.flag, pressing: flag), for: [item], undoManager: undoManager)
    }

    private func cullFullSize(rating: Int) {
        guard let item = fullSizeCullItem else { return }
        gallery.setRating(rating, for: [item], undoManager: undoManager)
    }

    /// Detail-pane cull actions. The detail view already resolves the toggle, so `change`
    /// sets the value directly; the `cullRevision` observer then refreshes the preview.
    private func updatePreviewItem(_ change: (GalleryItem) -> Void) {
        guard let id = selectedGalleryItem?.id,
              let item = gallery.items.first(where: { $0.id == id }) else { return }
        change(item)
    }

    /// Re-reads the selected item and the previewed one after a flag or rating
    /// changed, whichever surface changed it, an undo included. Same ids, so no
    /// image reloads.
    private func refreshPreviewItem() {
        if let id = selectedGalleryItem?.id, let fresh = gallery.items.first(where: { $0.id == id }) {
            selectedGalleryItem = fresh
        }
        if case let .galleryItem(shown) = previewState, let fresh = gallery.items.first(where: { $0.id == shown.id }) {
            previewState = .galleryItem(fresh)
        }
    }

    // MARK: - Compare

    private func cycleCompareCandidate(_ delta: Int) {
        guard let pair = comparePair,
              let select = gallery.items.first(where: { $0.id == pair.selectId }),
              let next = pair.cyclingCandidate(
                  by: delta, through: GalleryCull.siblings(of: select, in: gallery.items, family: params.modelFamily, order: gallerySort)
              ) else { return }
        comparePair = next
    }

    private func compareFlagCandidate(_ flag: PickFlag?) {
        guard let id = comparePair?.candidateId,
              let item = gallery.items.first(where: { $0.id == id }) else { return }
        gallery.setFlag(GalleryCull.toggled(item.flag, pressing: flag), for: [item], undoManager: undoManager)
    }

    private func compareRateCandidate(_ rating: Int) {
        guard let id = comparePair?.candidateId,
              let item = gallery.items.first(where: { $0.id == id }) else { return }
        gallery.setRating(rating, for: [item], undoManager: undoManager)
    }

    // MARK: - Generate

    private func toggleParams() {
        if paramsVisible {
            showingParams = false
        } else {
            revealParams()
        }
    }

    /// Shows the parameters, widening the window by what they lack.
    private func revealParams() {
        guard screenFitsParams else { return }
        showingParams = true
        if let paramsFrame {
            windowFrame.setFrame(paramsFrame)
        }
    }

    /// Generate ▸ Reset Parameters to Model Defaults. Menu only, so it can't happen by
    /// accident; Edit ▸ Undo puts the values back (HIG-W9-01).
    private func resetParameters() {
        PendingFieldCommit.flushAndEndEditing()
        guard let form = forms.active, let before = forms.resetActiveToModelDefaults(settings: settings) else { return }
        let after = form.startingValues
        // Every Flux model shares one form, so undo and redo put the picker back first, as a
        // replay's undo does: the values land on the model they were set on.
        let picker = forms.flux
        let selection = (model: picker.model, repo: picker.customModelRepo, base: picker.customBaseModel)
        let action = replayAction
        let put: (ModelStartingValues) -> Void = { values in
            action.armGuard(model: selection.model, customBase: selection.base)
            picker.customModelRepo = selection.repo
            picker.customBaseModel = selection.base
            picker.model = selection.model
            form.startingValues = values
        }
        UndoRegistration.register(
            undoManager,
            name: String(localized: "Reset Parameters", comment: "Edit ▸ Undo action name for Reset Parameters to Model Defaults"),
            undo: { put(before) },
            redo: { put(after) }
        )
        if !paramsVisible {
            // The form just changed: show it, rather than change one out of sight (HIG-W5-19).
            revealParams()
        }
    }

    /// Remix or Apply Settings. Remix also presses Generate, with the new seed.
    private func replay(_ sidecar: AnySidecar, _ mode: ReplayMode) {
        // Commit a half-typed field first, so its stale draft can't overwrite the settings applied below.
        PendingFieldCommit.flushAndEndEditing()
        let action = replayAction
        let before = action.capture(for: sidecar)
        guard action(sidecar, mode: mode) else { return }
        // Edit ▸ Undo puts the form back. Remix's queued job stays queued.
        if let before, let after = action.capture(for: sidecar), !before.matches(after) {
            UndoRegistration.register(undoManager, name: mode.undoName, undo: before.restore, redo: after.restore)
        }
        if mode == .remix {
            generate()
        } else if !paramsVisible {
            // The form just changed: show it, rather than change one out of sight (HIG-W5-19).
            revealParams()
        }
    }

    /// ``generateBlock``, without the form's content when the press brings
    /// its own: a scenario batch's prompts, or Remix's job.
    private func generateBlock(formContentGiven: Bool) -> GenerateBlock? {
        guard let form = forms.active else { return nil }
        return .resolve(
            libraryMissing: profiles.isLibraryMissing,
            pythonMissing: settings.toolchain.problem != nil,
            runsOnComfy: settings.runsOnComfy(currentSelection.variant),
            form: formContentGiven ? nil : form.generateBlock,
            folderNameIsValid: BoardName.problem(form.board) == nil
        )
    }

    /// One Generate press. The preview follows the first new job when nothing else was running.
    private func generate(count: Int = 1, scenarioPrompts: [String]? = nil) {
        // A scenario batch or Remix comes here without the button: it waits too
        // while every job would fail, or the folder name is refused.
        if generateBlock(formContentGiven: true) != nil {
            NSSound.beep()
            return
        }
        PendingFieldCommit.flushAndEndEditing()
        if let preview = generateAction(count: count, scenarioPrompts: scenarioPrompts) {
            selectedGalleryItem = nil
            previewState = preview
        }
    }
}
