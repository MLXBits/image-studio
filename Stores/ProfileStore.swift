import AppKit
import Foundation

/// The profiles, and switching between them.
///
/// A profile is a library folder plus its own notepad, prompt history,
/// templates, drafts, job history and thumbnail cache. Activating one points
/// ``AppSettings``, the five job stores and the gallery at that profile's data.
///
/// A switch runs in two steps so nothing from the outgoing profile lands in the
/// incoming one. ``requestSwitch(to:)`` puts the window into
/// ``Phase/switching(_:)``, which tears the old view tree down while the old
/// profile is still active — views that save drafts in `onDisappear` save them
/// to the old profile. The placeholder shown meanwhile then calls
/// ``completePendingSwitch()``.
@Observable
@MainActor
final class ProfileStore {
    enum Phase: Equatable {
        case ready
        case switching(UUID)
        /// The registry can't be read. Nothing is written until it's fixed.
        case failed(String)
    }

    /// Posted before a switch tears the window down, so windows that outlive it
    /// (the Scenario Generator panel) can stop work for the outgoing profile.
    static let willDeactivateNotification = Notification.Name("MLXBitsImageStudio.profileWillDeactivate")

    /// Absolute, standardized, symlink-resolved. Relative paths are returned
    /// as typed so validation can reject them.
    static func resolvedPath(_ path: String) -> String {
        let expanded = (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return expanded }
        return URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath().path
    }

    private(set) var registry = ProfileRegistry(activeProfileID: UUID(), profiles: [])
    private(set) var phase: Phase = .ready
    /// Whether the active library can take images: drives the banner in
    /// ``ContentView`` and the Settings library section.
    private(set) var libraryStatus: LibraryStatus = .unset
    /// Set when saving the profile list fails; shown as an alert.
    var lastError: AppAlert?

    @ObservationIgnored private let paths: ProfilePaths
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let jobStores: [any ProfileScopedJobStore]
    @ObservationIgnored private let gallery: GalleryStore
    @ObservationIgnored private let coordinator: GenerationCoordinator
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// The profile to delete once the switch away from it completes.
    @ObservationIgnored private var pendingRemoval: UUID?
    /// Holds the active library's grant (spec §4); see ``restartLibraryLease()``.
    @ObservationIgnored private var libraryLease: FileAccessLease?

    var profiles: [Profile] {
        registry.profiles
    }

    var activeProfile: Profile? {
        registry.activeProfile
    }

    var activeProfileID: UUID? {
        activeProfile?.id
    }

    /// The first profile — the one migration created. It can't be removed, and
    /// removing any other profile switches back to it.
    var defaultProfileID: UUID? {
        registry.profiles.first?.id
    }

    /// The active profile has a folder the app can't use right now: missing, or
    /// (App Store build) without access.
    var isLibraryMissing: Bool {
        libraryStatus == .missing || libraryStatus == .noAccess
    }

    /// The app's file access, for the views that choose library folders.
    var fileAccess: any FileAccess {
        settings.fileAccess
    }

    /// Remove acts on the active profile, which means switching away from it,
    /// so it's unavailable for the default profile and while switching is blocked.
    var canRemoveActiveProfile: Bool {
        phase == .ready && activeProfileID != defaultProfileID && switchBlockReason == nil
    }

    /// Why the active profile (or its folder) can't change right now, or `nil`.
    /// Output paths resolve when a job starts, so running or queued work would
    /// land in the next profile's library.
    var switchBlockReason: String? {
        ProfileSwitchGate.blockReason(
            isGenerating: coordinator.activeFamily != nil || jobStores.contains { $0.isRunning },
            queuedCount: jobStores.reduce(0) { $0 + $1.queuedCount }
        )
    }

    /// Loads the registry — migrating a pre-profiles install on first launch —
    /// and activates the active profile. Runs before anything else writes
    /// settings, so the migration reads `settings.json` as the old build left it.
    init(
        settings: AppSettings,
        jobStores: [any ProfileScopedJobStore],
        gallery: GalleryStore,
        coordinator: GenerationCoordinator,
        paths: ProfilePaths = .live,
        defaults: LegacyDefaults = UserDefaults.standard
    ) {
        self.settings = settings
        self.jobStores = jobStores
        self.gallery = gallery
        self.coordinator = coordinator
        self.paths = paths

        switch ProfileBootstrap.loadOrMigrate(paths: paths, defaults: defaults) {
        case let .failed(message):
            settings.suspendPersistence()
            phase = .failed(message)
            return
        case let .loaded(loaded):
            registry = loaded
            ProfileBootstrap.cleanUp(registry: loaded, paths: paths, defaults: defaults)
            // Saved now, not at the next settings change: until then the migration
            // re-runs each launch, and a launch without the checkout drops it.
            if settings.customPythonMigrationUnsaved {
                settings.persistGlobalNow()
            }
            let root = paths.thumbnailsRoot
            Task.detached(priority: .utility) { ProfileBootstrap.removeLooseThumbnails(in: root) }
        case let .migrated(migrated):
            registry = migrated
            ProfileBootstrap.cleanUp(registry: migrated, paths: paths, defaults: defaults)
            settings.persistGlobalNow()
            if let id = migrated.activeProfile?.id {
                let root = paths.thumbnailsRoot
                let target = paths.thumbnailDirectory(for: id)
                Task.detached(priority: .utility) {
                    ProfileBootstrap.adoptLooseThumbnails(from: root, into: target)
                }
            }
        }
        activateCurrentProfile()
        observeLibraryAvailability()
    }

    // MARK: - Switching

    /// Starts switching to profile `id`; no-op if switching is blocked.
    func requestSwitch(to id: UUID) {
        guard phase == .ready, id != activeProfileID, profiles.contains(where: { $0.id == id }),
              switchBlockReason == nil else { return }
        NotificationCenter.default.post(name: Self.willDeactivateNotification, object: self)
        for window in NSApp.windows {
            // Commit an in-progress text edit while the old profile is active,
            // and drop undo history that could restore its text afterwards.
            window.makeFirstResponder(nil)
            window.undoManager?.removeAllActions()
        }
        phase = .switching(id)
    }

    /// Finishes a switch once the old window content is gone. Safe to call
    /// more than once.
    func completePendingSwitch() {
        guard case let .switching(id) = phase else { return }
        let removing = pendingRemoval
        let removedLibrary = registry.profiles.first { $0.id == removing }?.libraryPath
        pendingRemoval = nil
        var next = registry
        next.activeProfileID = id
        next.profiles.removeAll { $0.id == removing }
        if save(next) {
            registry = next
            // Activation flushes the outgoing profile's pending saves into its
            // folders, so a removed profile's data is deleted only after that.
            activateCurrentProfile()
            if let removing {
                deleteData(for: removing)
                if let removedLibrary, !removedLibrary.isEmpty {
                    settings.fileAccess.forget(removedLibrary)
                }
            }
        }
        phase = .ready
    }

    private func activateCurrentProfile() {
        guard let profile = activeProfile else { return }
        let dir = paths.dataDirectory(for: profile.id)
        settings.activateProfile(contentURL: paths.profileFile(for: profile.id), libraryPath: profile.libraryPath)
        for store in jobStores {
            store.activate(profileDirectory: dir)
        }
        gallery.activate(thumbnailDirectory: paths.thumbnailDirectory(for: profile.id))
        refreshLibraryAvailability()
    }

    // MARK: - Creating, renaming, removing

    /// Adds a profile and returns its ID, or the reason it can't be created.
    func createProfile(name: String, libraryPath: String) -> Result<UUID, ProfileError> {
        if let problem = ProfileRules.nameProblem(name, profiles: profiles, excluding: nil) {
            return .failure(ProfileError(problem.message))
        }
        if let problem = libraryProblem(for: libraryPath, excluding: nil) {
            return .failure(ProfileError(problem))
        }
        let profile = Profile(
            id: UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            libraryPath: Self.resolvedPath(libraryPath)
        )
        var next = registry
        next.profiles.append(profile)
        guard save(next) else { return .failure(ProfileError(lastError?.message ?? "Couldn't save the profile list.")) }
        registry = next
        return .success(profile.id)
    }

    func renameProfile(_ id: UUID, to name: String) -> ProfileError? {
        if let problem = ProfileRules.nameProblem(name, profiles: profiles, excluding: id) {
            return ProfileError(problem.message)
        }
        guard let idx = registry.profiles.firstIndex(where: { $0.id == id }) else { return nil }
        var next = registry
        next.profiles[idx].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard save(next) else { return ProfileError(lastError?.message ?? "Couldn't save the profile list.") }
        registry = next
        return nil
    }

    /// Removes the active profile with its app-side data (notepad, history,
    /// templates, drafts, job history, thumbnails), switching to the default
    /// profile. Its library folder and images are left on disk.
    func removeActiveProfile() {
        guard canRemoveActiveProfile, let id = activeProfileID, let fallback = defaultProfileID else { return }
        pendingRemoval = id
        requestSwitch(to: fallback)
        if phase == .ready {
            pendingRemoval = nil
        }
    }

    // MARK: - Library folder

    /// Points the active profile at another library folder. `createIfMissing`
    /// is only for the first-run default (`~/MLXBits Image Studio`); a chosen
    /// folder must already exist.
    func changeActiveLibrary(to path: String, createIfMissing: Bool = false) -> ProfileError? {
        guard let id = activeProfileID, let idx = registry.profiles.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        if let reason = switchBlockReason {
            return ProfileError(reason)
        }
        let resolved = Self.resolvedPath(path)
        if createIfMissing, ruleProblem(for: resolved, excluding: id) == nil {
            try? FileManager.default.createDirectory(
                at: URL(fileURLWithPath: resolved), withIntermediateDirectories: true
            )
        }
        if let problem = libraryProblem(for: resolved, excluding: id) {
            return ProfileError(problem)
        }
        var next = registry
        next.profiles[idx].libraryPath = resolved
        guard save(next) else { return ProfileError(lastError?.message ?? "Couldn't save the profile list.") }
        registry = next
        settings.applyLibraryPath(resolved)
        // A gallery undo from the old library would restore into it and rescan
        // that folder over the new one.
        for window in NSApp.windows {
            window.undoManager?.removeAllActions()
        }
        restartLibraryLease()
        gallery.activate(thumbnailDirectory: paths.thumbnailDirectory(for: id), preservingLocks: true)
        gallery.scan(outputDir: resolved)
        refreshLibraryAvailability()
        return nil
    }

    /// Why `path` can't be a library for a profile other than `excluding`, or
    /// `nil`. Resolves symlinks so a link to another library is caught too.
    func libraryProblem(for path: String, excluding: UUID?) -> String? {
        if let problem = ruleProblem(for: path, excluding: excluding) {
            return problem
        }
        let resolved = Self.resolvedPath(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir) else {
            return "That folder doesn't exist."
        }
        guard isDir.boolValue else { return "That's a file, not a folder." }
        guard FileManager.default.isWritableFile(atPath: resolved) else { return "That folder isn't writable." }
        return nil
    }

    /// Re-checks the active library folder, holding its grant while it's there,
    /// and rescans when it comes back.
    func refreshLibraryAvailability() {
        // A library that was missing gets its grant started afresh: one started
        // before its drive was unplugged doesn't carry over to the remount.
        if isLibraryMissing {
            libraryLease?.end()
            libraryLease = nil
        }
        restartLibraryLease()
        let status = settings.libraryStatus
        let cameBack = isLibraryMissing && status == .available
        libraryStatus = status
        if cameBack {
            gallery.scan(outputDir: settings.outputDir)
        }
    }

    // MARK: - Private

    /// Holds the active library's grant: started when a profile activates (or
    /// its drive comes back), ended when another takes its place. The new lease
    /// starts before the old ends.
    private func restartLibraryLease() {
        let next = settings.fileAccess.beginAccess(toAvailable: [settings.outputDir])
        libraryLease?.end()
        libraryLease = next
    }

    /// The same/inside/contains rules against every other profile, with all
    /// paths symlink-resolved first.
    private func ruleProblem(for path: String, excluding: UUID?) -> String? {
        let others = profiles.map {
            Profile(id: $0.id, name: $0.name, libraryPath: Self.resolvedPath($0.libraryPath))
        }
        return ProfileRules.libraryProblem(path: Self.resolvedPath(path), profiles: others, excluding: excluding)?
            .message
    }

    private func deleteData(for id: UUID) {
        try? FileManager.default.removeItem(at: paths.dataDirectory(for: id))
        try? FileManager.default.removeItem(at: paths.thumbnailDirectory(for: id))
    }

    private func save(_ next: ProfileRegistry) -> Bool {
        do {
            try ProfileBootstrap.write(next, to: paths.registry)
            return true
        } catch {
            lastError = AppAlert(
                title: String(localized: "Couldn't Save the Profile List", comment: "Alert title"),
                message: AppAlert.sentences(
                    AppAlert.reason(error),
                    String(localized: "Your profiles are as they were before the change.", comment: "Profile list save failed")
                )
            )
            return false
        }
    }

    private func observeLibraryAvailability() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshLibraryAvailability() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLibraryAvailability() }
        })
    }
}

/// A user-facing reason a profile action was refused.
struct ProfileError: Error, Equatable {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}
