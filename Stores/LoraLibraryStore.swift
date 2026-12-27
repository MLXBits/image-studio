import Foundation

/// Persistent catalog of curated ``LibraryLora`` entries and saved ``LoraStack``
/// combos. Kept separate from ``AppSettings`` (already large) since it's a
/// distinct domain; persisted to its own `lora-library.json` in the shared app
/// support directory.
///
/// Injected into the SwiftUI environment at the app root and read via
/// `@Environment(LoraLibraryStore.self)`.
@Observable
final class LoraLibraryStore {
    private struct Stored: Codable {
        var library: [LibraryLora]?
        var stacks: [LoraStack]?
    }

    /// The LoRA names one server's `/models/loras` returned, keyed by that server's normalized base URL so a list from one
    /// server is never read as another's.
    struct ServerLoraInventory: Equatable {
        let baseURL: String
        let names: Set<String>
    }

    private static let fileURL: URL =
        AppSettings.appSupportURL.appendingPathComponent("lora-library.json")

    /// `library` and `stacks` with entry `id` moved to `newPath` (Locate…), and
    /// every other entry and stack LoRA that used its old path following it.
    static func relocating(
        _ id: UUID, to newPath: String, library: [LibraryLora], stacks: [LoraStack]
    ) -> (library: [LibraryLora], stacks: [LoraStack]) {
        guard let oldPath = library.first(where: { $0.id == id })?.path else { return (library, stacks) }
        var library = library
        for i in library.indices where library[i].path == oldPath {
            library[i].path = newPath
        }
        let stacks = stacks.map { stack in
            var stack = stack
            for i in stack.loras.indices where stack.loras[i].path == oldPath {
                stack.loras[i].path = newPath
            }
            return stack
        }
        return (library, stacks)
    }

    /// The paths a library edit moved (Locate…), old to new, matched by entry.
    static func movedPaths(from old: [LibraryLora], to updated: [LibraryLora]) -> [String: String] {
        let before = Dictionary(old.map { ($0.id, $0.path) }) { first, _ in first }
        var moved: [String: String] = [:]
        for entry in updated {
            if let path = before[entry.id], path != entry.path {
                moved[path] = entry.path
            }
        }
        return moved
    }

    /// Checks every entry for the path, since a hand-edited entry can share it with the server's.
    static func isMissingFromServer(_ member: LoraEntry, family: ModelFamily, library: [LibraryLora]) -> Bool {
        !library.contains { $0.path == member.path && $0.isServerLoRA && $0.modelFamily == family }
    }

    /// True for a server LoRA that the configured server's latest discovery pass no longer lists — the file was removed or
    /// renamed there. False with no inventory, or one taken from a different server than `configuredURL` (normalized): an
    /// unreachable or just-changed server never marks entries gone, and never hides removal on another server's list.
    static func isGoneFromServer(_ entry: LibraryLora, inventory: ServerLoraInventory?, configuredURL: String) -> Bool {
        guard entry.isServerLoRA, let inventory, !configuredURL.isEmpty, inventory.baseURL == configuredURL else { return false }
        return !inventory.names.contains(entry.path)
    }

    /// `library` without entry `id`, and `stacks` without the members that used its path — unless another entry (a twin at a
    /// different strength) still catalogs that file, in which case stacks keep it.
    static func deleting(
        _ id: UUID, library: [LibraryLora], stacks: [LoraStack]
    ) -> (library: [LibraryLora], stacks: [LoraStack]) {
        guard let path = library.first(where: { $0.id == id })?.path else { return (library, stacks) }
        let library = library.filter { $0.id != id }
        guard !library.contains(where: { $0.path == path }) else { return (library, stacks) }
        let stacks = stacks.map { stack in
            var stack = stack
            stack.loras.removeAll { $0.path == path }
            return stack
        }
        return (library, stacks)
    }

    /// This generation's Flux LoRAs after the library's defaults change from
    /// `old` to `new`: a default located again (Locate…) moves to its new
    /// file, notes follow the library, and new defaults are added.
    static func followingDefaults(_ loras: [LoraEntry], from old: [LoraEntry], to new: [LoraEntry]) -> [LoraEntry] {
        let oldPaths = Dictionary(old.map { ($0.id, $0.path) }) { first, _ in first }
        let moves = new.compactMap { entry in oldPaths[entry.id].flatMap { $0 == entry.path ? nil : ($0, entry.path) } }
        let moved = Dictionary(moves) { first, _ in first }
        let notes = new.compactMap { $0.notes.isEmpty ? nil : ($0.path, $0.notes) }
        let notesByPath = Dictionary(notes) { first, _ in first }
        var loras = loras
        for i in loras.indices {
            loras[i].path = moved[loras[i].path] ?? loras[i].path
            if let note = notesByPath[loras[i].path] {
                loras[i].notes = note
            }
        }
        let currentPaths = Set(loras.map(\.path))
        for entry in new where !currentPaths.contains(entry.path) && entry.modelFamily == .flux {
            loras.append(entry)
        }
        return loras
    }

    var library: [LibraryLora] {
        didSet { save() }
    }

    var stacks: [LoraStack] {
        didSet { save() }
    }

    /// What the latest successful `/models/loras` pass returned, and from which server; `nil` until one runs this session.
    /// Not persisted: it only decides which server entries may be removed (see ``isGoneFromServer(_:configuredURL:)``).
    private(set) var serverLoraInventory: ServerLoraInventory?

    /// Whether the last ``save()`` worked, and the alert for the first that didn't.
    var saveFailure = SaveFailure()

    /// Default-flagged entries across all families; observed by ContentView to
    /// react when the default set (or a default's notes/strength) changes.
    var allDefaultLoras: [LoraEntry] {
        library.filter(\.isDefault).map { $0.toEntry() }
    }

    @ObservationIgnored private let saveDebouncer = Debouncer()

    init() {
        let stored = StoredJSON.load(Stored.self, from: Self.fileURL) ?? Stored()
        library = stored.library ?? []
        stacks = stored.stacks ?? []
    }

    // MARK: - Queries

    /// Library entries for `family`, sorted by display name.
    func entries(for family: ModelFamily) -> [LibraryLora] {
        library
            .filter { $0.modelFamily == family }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Library entries visible in a picker for `family`, given whether that family currently routes generation to a
    /// ComfyUI server. When `routedToComfyUI` is true, only auto-cataloged server LoRAs (``LibraryLora/isServerLoRA``)
    /// are returned — local-disk entries are meaningless on the remote box and would be submitted as unresolvable paths.
    /// When false, all entries for the family return (the normal mflux case). This is the single "hide local / show remote"
    /// gate: pickers call this instead of ``entries(for:)`` so behavior stays consistent across every surface.
    func visibleEntries(for family: ModelFamily, routedToComfyUI: Bool) -> [LibraryLora] {
        let all = entries(for: family)
        guard routedToComfyUI else { return all }
        return all.filter(\.isServerLoRA)
    }

    /// Saved stacks for `family`, sorted by display name.
    func stacks(for family: ModelFamily) -> [LoraStack] {
        stacks
            .filter { $0.modelFamily == family }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// True when `member` can't be submitted to a ComfyUI server for `family`: its path doesn't match an auto-cataloged server entry
    /// of that family, so it's a local-disk path or a LoRA the user deleted from the library.
    func isMissingFromServer(_ member: LoraEntry, family: ModelFamily) -> Bool {
        Self.isMissingFromServer(member, family: family, library: library)
    }

    /// Members of `stack` that can't run under the current routing. Only ComfyUI routing has a catalog to check against.
    func missingMembers(of stack: LoraStack, routedToComfyUI: Bool) -> [LoraEntry] {
        guard routedToComfyUI else { return [] }
        return stack.loras.filter { isMissingFromServer($0, family: stack.modelFamily) }
    }

    /// The library entry matching `path` (identity key), if cataloged.
    func libraryEntry(path: String) -> LibraryLora? {
        library.first { $0.path == path }
    }

    /// Per-job entries for every default-flagged library LoRA of `family`,
    /// at their library strength. This is the single source of the "default
    /// LoRAs" applied to new generations.
    func defaultLoras(for family: ModelFamily) -> [LoraEntry] {
        entries(for: family).filter(\.isDefault).map { $0.toEntry() }
    }

    // MARK: - Server LoRA cataloging (ComfyUI)

    /// Auto-catalogs a batch of server-side LoRA names from a ComfyUI `/models/loras` discovery pass into this library,
    /// one ``LibraryLora`` per name whose base model the heuristic could confidently place. Names that don't match any
    /// image family (e.g. video-model LoRAs) are *not* auto-added — they surface in the "Unclassified" group for manual
    /// placement instead, so we never force a wrong base-model assignment onto user-visible state.
    ///
    /// Idempotent: an existing entry keyed by `path` (the full relative name) is left completely untouched, so any SFW/NSFW
    /// rating, default strength, tags, or trigger words the user set on a previous run survive re-discovery. Only names that
    /// have never been cataloged are inserted here, with a sensible default strength and an `.unrated` rating to nudge the
    /// user to classify content they'll actually use. Returns the number of *new* entries added (0 when everything is known).
    @discardableResult
    func catalogServerLoras(names: [String], baseURL: String) -> Int {
        serverLoraInventory = ServerLoraInventory(baseURL: baseURL, names: Set(names))
        var added = 0
        for name in names {
            guard !name.isEmpty else { continue }
            // Identity key is the full relative path exactly as `/models/loras` returned it (e.g. `krea2/foo.safetensors`).
            // ComfyUI guarantees these are unique server-side, so no basename-collision handling is needed here; using the
            // verbatim name also means submission to a `LoraLoader.lora_name` node needs zero transformation later.
            if libraryEntry(path: name) != nil {
                continue
            }
            guard let family = LoraBaseModelHeuristic.guess(for: name).family else { continue }
            // Display name is the basename (path component after the last slash) so `krea2/Foo.safetensors` reads "Foo"
            // in the picker, not a path. The full relative path stays as the identity / submission key on `.path`.
            let base = (name as NSString).lastPathComponent
            library.append(LibraryLora(
                name: base,
                path: name,
                modelFamily: family,
                defaultStrength: 1.0,
                rating: .unrated,
                isServerLoRA: true
            ))
            added += 1
        }
        return added
    }

    /// `rawURL` is the URL as configured in settings; it is normalized the way discovery normalizes it.
    func isGoneFromServer(_ entry: LibraryLora, configuredURL rawURL: String) -> Bool {
        Self.isGoneFromServer(
            entry, inventory: serverLoraInventory, configuredURL: ComfyUIClient.Config.normalize(rawURL)
        )
    }

    // MARK: - Mutations

    func upsert(_ entry: LibraryLora) {
        if let idx = library.firstIndex(where: { $0.id == entry.id }) {
            library[idx] = entry
        } else {
            library.append(entry)
        }
    }

    func relocate(_ id: UUID, to newPath: String) {
        let next = Self.relocating(id, to: newPath, library: library, stacks: stacks)
        library = next.library
        stacks = next.stacks
    }

    func deleteLibrary(id: UUID) {
        let next = Self.deleting(id, library: library, stacks: stacks)
        library = next.library
        stacks = next.stacks
    }

    func upsert(_ stack: LoraStack) {
        if let idx = stacks.firstIndex(where: { $0.id == stack.id }) {
            stacks[idx] = stack
        } else {
            stacks.append(stack)
        }
    }

    func deleteStack(id: UUID) {
        stacks.removeAll { $0.id == id }
    }

    // MARK: - Legacy migration

    /// One-time fold of the pre-library `AppSettings.defaultLoras` list into
    /// `LibraryLora.isDefault` flags, cataloging any entry not yet in the
    /// library. Drains the legacy list so it never reapplies.
    func migrateLegacyDefaults(from settings: AppSettings) {
        let legacy = settings.drainLegacyDefaultLoras()
        guard !legacy.isEmpty else { return }
        for entry in legacy {
            if let idx = library.firstIndex(
                where: { $0.path == entry.path && $0.modelFamily == entry.modelFamily }
            ) {
                library[idx].isDefault = true
                library[idx].defaultStrength = entry.strength
            } else {
                library.append(LibraryLora(
                    path: entry.path,
                    modelFamily: entry.modelFamily,
                    defaultStrength: entry.strength,
                    notes: entry.notes,
                    isDefault: true
                ))
            }
        }
    }

    // MARK: - Persistence

    private func save() {
        saveDebouncer.schedule { [weak self] in self?.saveNow() }
    }

    private func saveNow() {
        let stored = Stored(library: library, stacks: stacks)
        do {
            try FileManager.default.createDirectory(
                at: AppSettings.appSupportURL, withIntermediateDirectories: true
            )
            let enc = JSONEncoder()
            enc.outputFormatting = .prettyPrinted
            let data = try enc.encode(stored)
            try data.write(to: Self.fileURL, options: .atomic)
            saveFailure.succeeded()
        } catch {
            saveFailure.failed(.saveFailed(
                String(localized: "Couldn't Save the LoRA Library", comment: "Alert title"), error: error
            ))
        }
    }
}

// MARK: - Trigger words

/// Appends any trigger phrase from `triggers` not already present in `prompt`
/// (case-insensitive), comma-joined onto the end. No-op for empty triggers.
/// Trigger phrases are split on commas so a multi-phrase field only adds the
/// parts that are missing.
func insertTriggerWords(_ triggers: String, into prompt: String) -> String {
    let phrases = triggers
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    guard !phrases.isEmpty else { return prompt }

    let lowerPrompt = prompt.lowercased()
    let missing = phrases.filter { !lowerPrompt.contains($0.lowercased()) }
    guard !missing.isEmpty else { return prompt }

    let addition = missing.joined(separator: ", ")
    let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
        return addition
    }
    let separator = trimmed.hasSuffix(",") ? " " : ", "
    return trimmed + separator + addition
}
