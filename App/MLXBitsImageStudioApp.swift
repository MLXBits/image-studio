import SwiftUI

struct MLXBitsImageStudioApp: App {
    static let mainWindowID = "main"

    /// The support nudge's count: the images every runner saves (spec §5).
    private static func makeSupport(testHost: Bool, runners: [any JobOutcomeReporting]) -> SupportStore {
        let support = SupportStore(
            defaults: testHost ? UserDefaults(suiteName: "MLXBitsImageStudio.TestHost") ?? .standard : .standard
        )
        for runner in runners {
            runner.onImagesLanded = { support.recordImages($0) }
        }
        return support
    }

    private static func makeTipJar(support: SupportStore, testHost: Bool) -> TipJarStore {
        let tipJar = TipJarStore(storefront: StoreKitStorefront()) { support.noteTipped() }
        // Tips interrupted last launch, or approved later, are finished as
        // soon as the app starts (spec §5).
        if BuildFlavor.isAppStore, !testHost {
            tipJar.startFinishingTransactions()
        }
        return tipJar
    }

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings: AppSettings
    @State private var profiles: ProfileStore
    @State private var gallery: GalleryStore
    @State private var driverController: MfluxDriverController
    @State private var families: FamilyRegistry
    /// Nil in a test run, which leaves the dock alone.
    @State private var dockProgress: DockProgressTile?
    @State private var coordinator: GenerationCoordinator
    @State private var timing: TimingStore
    /// Starts the next family's jobs when a queue drains, with or without a window.
    @State private var handOff: QueueHandOff
    @State private var loraLibrary = LoraLibraryStore()
    @State private var updateChecker = UpdateChecker()
    @State private var backendModels = BackendModelStore()
    @State private var modelDownloads = ModelDownloadStore()
    /// Models window downloads, which outlive the Settings window (#27).
    @State private var weightDownloads = WeightDownloadStore()
    @State private var router = ModelManagerRouter()
    /// The Dock menu's and the menu bar's requests to the main window.
    @State private var requests = MainWindowRequests()
    @State private var openWindows = OpenWindows()
    @State private var support: SupportStore
    @State private var tipJar: TipJarStore
    /// DMG only: whether launch asks GitHub for a newer release (Settings ▸ Downloads).
    @AppStorage(UpdateChecker.autoCheckKey) private var autoCheckForUpdates = true

    var body: some Scene {
        // One main window, as a `Window` scene: macOS lists it in the Window
        // menu, so it can be reopened after it's closed (App Review, guideline 4).
        Window("MLXBits Image Studio", id: Self.mainWindowID) {
            profileContent
                .environment(profiles)
                .environment(settings)
                .environment(gallery)
                .environment(families)
                .environment(coordinator)
                .environment(timing)
                .environment(driverController)
                .environment(loraLibrary)
                .environment(updateChecker)
                .environment(backendModels)
                .environment(modelDownloads)
                // The model button re-checks what is downloaded when a Models window download ends.
                .environment(weightDownloads)
                .environment(router)
                .environment(support)
                .environment(requests)
                .frame(minWidth: PaneLayout.windowMinWidth, minHeight: 600)
                // Launch-time update check, unless turned off in Settings (HIG-W9-08);
                // drives the toolbar badge when a newer GitHub release exists.
                // Coalesced, so reopening the window checks once.
                .task {
                    if autoCheckForUpdates {
                        await updateChecker.check()
                    }
                }
                .onAppear {
                    appDelegate.workInProgress = { [coordinator, weightDownloads, modelDownloads] in
                        QuitPrompt.Work(
                            generating: coordinator.activeFamily != nil,
                            downloads: weightDownloads.runningCount + modelDownloads.active.count
                        )
                    }
                }
                .modifier(DockMenuInstaller(
                    delegate: appDelegate, queues: queues, imagesLeft: { [families] in families.imagesLeft },
                    requests: requests
                ))
        }
        .windowResizability(.contentMinSize)
        // A first launch, or one with no saved frame: room for every pane (HIG-W1-07).
        .defaultSize(width: 1400, height: 900)
        .defaultPosition(.center)
        .commands {
            FileCommands(context: menuBar)
            AboutCommands(updates: updateChecker)
            // View ▸ Show/Hide Toolbar and Customize Toolbar… (HIG-W3-03, HIG-W3-07).
            ToolbarCommands()
            MainWindowCommands(context: menuBar)
            GenerateCommands(context: menuBar)
            ImageCommands()
            HelpCommands(settings: settings)
        }

        // About, Support and Keyboard Shortcuts open from the app and Help menus,
        // so they stay out of the Window menu's list (HIG-W2-13).
        Window("Keyboard Shortcuts", id: KeyboardShortcutsView.windowID) {
            KeyboardShortcutsView()
        }
        .defaultSize(width: 500, height: 620)
        .commandsRemoved()

        Window("About MLXBits Image Studio", id: AboutCommands.windowID) {
            AboutView()
                .environment(updateChecker)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environment(profiles)
                .environment(settings)
                .environment(gallery)
                .environment(driverController)
                .environment(loraLibrary)
                .environment(support)
                .environment(weightDownloads)
                .environment(router)
        }
        .windowResizability(.contentSize)

        // Window ▸ Show Notepad is the menu bar's own item (HIG-W2-11).
        Window("Notepad", id: NotepadView.windowID) {
            NotepadView()
                .environment(settings)
                .tracksOpenWindow(\.notepad, in: openWindows)
        }
        .defaultSize(width: 640, height: 560)
        .commandsRemoved()

        Window("Models", id: ModelManagerView.windowID) {
            ModelManagerView()
                .environment(settings)
                .tracksOpenWindow(\.models, in: openWindows)
                .environment(weightDownloads)
                .environment(modelDownloads)
                .environment(router)
                .environment(coordinator)
        }
        .defaultSize(width: 900, height: 560)
        .windowResizability(.contentMinSize)
        .defaultPosition(.center)
        // Window ▸ Models is the menu bar's own item, which opens at the main
        // window's model; the scene's default item would list it twice.
        .commandsRemoved()

        Window("Support MLXBits Image Studio", id: SupportView.windowID) {
            SupportView()
                .environment(support)
                .environment(tipJar)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commandsRemoved()
    }

    /// Every family's queue, for the menu bar and the Dock menu.
    private var queues: FamilyQueues {
        FamilyQueues(
            all: families.all,
            settings: settings, coordinator: coordinator, timing: timing, driverController: driverController
        )
    }

    private var menuBar: MenuBarContext {
        MenuBarContext(
            settings: settings, queues: queues, profiles: profiles, backendModels: backendModels,
            driver: driverController, requests: requests, openWindows: openWindows
        )
    }

    /// The main window's content for the current profile phase. ContentView is
    /// keyed by the profile, so a switch rebuilds it — and all its per-window
    /// state — from the new profile's data.
    @ViewBuilder private var profileContent: some View {
        switch profiles.phase {
        case .ready:
            ContentView().id(profiles.activeProfileID)
        case .switching:
            ProfileSwitchingView()
        case let .failed(message):
            ProfileUnavailableView(message: message)
        }
    }

    init() {
        let settings = AppSettings()
        // The unit tests run inside this app. Keep a test run away from the real
        // profile data — the user's own build may be running against it — by
        // giving it a throwaway profile folder and writing no settings.
        let testHost = TestHost.isActive
        if testHost {
            settings.suspendPersistence()
        }
        // The models folder and other folder settings stay reachable all
        // session (spec §4). didSet doesn't run for init's own assignments.
        settings.refreshSessionAccess()
        let gallery = GalleryStore()
        let coordinator = GenerationCoordinator()
        // The registry builds every family's store and runner, and is handed to
        // State here: a runner given as a property default and then mutated in
        // init is not the instance SwiftUI installs, so it ran without the driver.
        let driver = MfluxDriverController(settings: settings)
        let families = FamilyRegistry(driver: driver)
        // Before anything else writes settings: the first launch after the
        // profiles update migrates settings.json as the old build left it.
        let profiles = ProfileStore(
            settings: settings,
            jobStores: families.jobStores,
            gallery: gallery,
            coordinator: coordinator,
            paths: testHost ? .throwaway() : .live,
            defaults: testHost ? UserDefaults(suiteName: "MLXBitsImageStudio.TestHost") ?? .standard : .standard
        )
        _settings = State(initialValue: settings)
        _profiles = State(initialValue: profiles)
        _gallery = State(initialValue: gallery)
        _coordinator = State(initialValue: coordinator)
        _driverController = State(initialValue: driver)
        _families = State(initialValue: families)
        let timing = TimingStore()
        _timing = State(initialValue: timing)
        _handOff = State(initialValue: QueueHandOff {
            FamilyQueues(
                all: families.all, settings: settings, coordinator: coordinator, timing: timing, driverController: driver
            )
        })
        let support = Self.makeSupport(testHost: testHost, runners: families.reporters)
        // A test run finishes jobs in the background; it must not post notifications.
        if !testHost {
            // The runners hold the notifier.
            let notifier = FinishNotifier { families.imagesQueued }
            for reporter in families.reporters {
                reporter.onJobFinished = { notifier.jobFinished($0) }
            }
            _dockProgress = State(initialValue: DockProgressTile {
                DockProgressTile.Reading(
                    imagesLeft: families.imagesLeft, landed: families.imagesLanded, isRunning: families.isAnyRunning
                )
            })
        }
        _support = State(initialValue: support)
        _tipJar = State(initialValue: Self.makeTipJar(support: support, testHost: testHost))
        // Partial downloads nothing will resume (#18), off the main thread. Then
        // ask mflux which models are downloaded (#19): the sweep changes the
        // folders it asks about, which would make its answers stale at once.
        if !testHost {
            // The Flux runner's --base-model probe imports mflux (seconds); start it now.
            settings.startProbeWarmUps()
            let hubDir = settings.hfHubDir
            Task {
                await Task.detached(priority: .utility) { ModelDownloadStore.removeAbandonedPartials(hubDir: hubDir) }.value
                await HFCacheVerdictStore.shared.refresh(settings: settings)
            }
        }
        // Fold any pre-library default-LoRA list into LibraryLora.isDefault flags.
        loraLibrary.migrateLegacyDefaults(from: settings)
    }
}

/// Replaces the standard "About" menu item so it opens our custom About window,
/// which shows the running version and checks GitHub for the latest release.
struct AboutCommands: Commands {
    static let windowID = "about"

    let updates: UpdateChecker

    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // About stands alone in its group; Check for Updates (DMG build) and
        // Support follow it in groups of their own (HIG-W2-12).
        CommandGroup(replacing: .appInfo) {
            Button("About MLXBits Image Studio") {
                openWindow(id: Self.windowID)
            }
            // The toolbar's update badge, as a command (HIG-W3-03). About shows
            // the result, and the release's link when there is one.
            if updates.isEnabled {
                Divider()
                Button("Check for Updates…") {
                    openWindow(id: Self.windowID)
                    Task { await updates.check() }
                }
            }
        }
        CommandGroup(after: .appSettings) {
            Button("Support MLXBits Image Studio…") {
                openWindow(id: SupportView.windowID)
            }
        }
    }
}
