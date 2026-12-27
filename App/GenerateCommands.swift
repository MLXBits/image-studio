import SwiftUI

/// The Generate menu. Stop, Retry All Failed Jobs and the unloads read
/// app-wide state, so they work whichever window is in front, or with none
/// open (HIG-W2-03); the rest act on the main window (HIG-W2-05). Remove
/// Finished Jobs… asks first, so it needs the main window too.
struct GenerateCommands: Commands {
    let context: MenuBarContext

    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.modelSwitch) private var modelSwitch
    @FocusedValue(\.promptHistory) private var promptHistory
    @FocusedValue(\.promptTemplates) private var promptTemplates
    @FocusedValue(\.scenarioGenerator) private var scenarioGenerator

    var body: some Commands {
        CommandMenu("Generate") {
            generateItems
            Divider()
            formItems
            Divider()
            Button("Retry All Failed Jobs") { context.queues.retryAllFailed() }
                .disabled(!context.queues.hasFailedJobs)
            Button("Remove Finished Jobs…") { window?.removeFinishedJobs() }
                .disabled(!formIsFree || !context.queues.hasFinishedJobs)
            Divider()
            unloadItems
        }
    }

    /// A main window is in front with no sheet up, and the viewer or Compare
    /// isn't covering the form it would act on (HIG-W4-09).
    private var formIsFree: Bool {
        window?.isFree == true
    }

    /// As `formIsFree`, and the parameters are showing: the prompt tools'
    /// popovers open there.
    private var paneIsFree: Bool {
        formIsFree && window?.showingParams == true
    }

    private var canGenerate: Bool {
        formIsFree && window?.canGenerate == true
    }

    @ViewBuilder private var generateItems: some View {
        let settings = context.settings
        Button(GenerateTitle.current(isAnyRunning: context.queues.isAnyRunning).title) { window?.generate() }
            .keyboardShortcut(KeyboardShortcutCatalog.generate)
            .disabled(!canGenerate)
        // The batch button's sizes. ⌥⌘↵ makes the size set in Settings ▸ Generation.
        Menu("Generate Batch") {
            ForEach(
                BatchSizes.counts(preset: settings.batchShortcutPreset, custom: settings.batchShortcutCustomCount),
                id: \.self
            ) { count in
                if count == settings.batchShortcutCount {
                    Button("\(count) Images") { window?.generateBatch(count) }
                        .keyboardShortcut(KeyboardShortcutCatalog.generateBatch)
                } else {
                    Button("\(count) Images") { window?.generateBatch(count) }
                }
            }
        }
        .disabled(!canGenerate)
        // Stop is the Dock menu's twin; Stop All empties the queue too (⌘.).
        Button("Stop") { context.queues.stopRunning() }
            .disabled(!context.queues.isAnyRunning)
        Button("Stop All") { context.queues.stopAll() }
            .keyboardShortcut(KeyboardShortcutCatalog.stopAll)
            .disabled(!context.queues.isAnyRunning)
    }

    /// The parameters pane's own commands; each needs its control on screen.
    @ViewBuilder private var formItems: some View {
        Menu("Model") {
            modelSwitch
        }
        .disabled(modelSwitch == nil || !formIsFree)
        Button("Prompt History…") { promptHistory?.perform() }
            .disabled(promptHistory == nil || !paneIsFree)
        Button("Style Templates…") { promptTemplates?.perform() }
            .disabled(promptTemplates == nil || !paneIsFree)
        // A panel of its own: the parameters needn't be showing (HIG-W1-12).
        Button(scenarioGenerator?.isShowing == true ? "Hide Scenario Generator" : "Show Scenario Generator") {
            scenarioGenerator?.toggle()
        }
        .keyboardShortcut(KeyboardShortcutCatalog.showScenarioGenerator)
        .disabled(scenarioGenerator == nil || !formIsFree)
        Button("Clear Fixed Seed") { window?.clearFixedSeed?() }
            .disabled(!formIsFree || window?.clearFixedSeed == nil)
        // Menu only, with no shortcut: a reset you can't trigger by accident (HIG-W9-01).
        Button("Reset Parameters to Model Defaults") { window?.resetParameters?() }
            .disabled(!formIsFree || window?.resetParameters == nil)
    }

    /// The model button's eject and the residency pills' unload buttons.
    @ViewBuilder private var unloadItems: some View {
        let backends = context.backendModels
        Button("Unload Warm Model") { context.driver.eject() }
            .disabled(!context.driver.isLoaded || context.driver.isGenerating)
        Button("Unload ComfyUI Models") { backends.ejectComfy() }
            .disabled(!backends.canEjectComfy || backends.localRunInFlight)
        Button("Unload LLM Models") { backends.ejectAllLM() }
            .disabled(!backends.lmHasResidency || context.settings.llmBackend != .remote)
    }
}

/// The batch sizes Generate offers: the button's menu and Generate ▸ Generate Batch.
nonisolated enum BatchSizes {
    /// 3, 5 and 10, then the custom size when Settings picks it and it isn't one of them.
    static func counts(preset: Int, custom: Int) -> [Int] {
        let counts = [3, 5, 10]
        return preset == 0 && !counts.contains(custom) ? counts + [custom] : counts
    }
}

/// Generate's title, in the Generate menu and on the toolbar: a press while a job
/// runs queues the next one.
nonisolated enum GenerateTitle: Equatable {
    case generate
    case addToQueue

    static func current(isAnyRunning: Bool) -> Self {
        isAnyRunning ? .addToQueue : .generate
    }

    var title: LocalizedStringKey {
        switch self {
        case .generate: "Generate"
        case .addToQueue: "Add to Queue"
        }
    }
}
