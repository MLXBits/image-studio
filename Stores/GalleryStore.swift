import AppKit
import Foundation
import UniformTypeIdentifiers

struct GalleryItem: Identifiable, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    let id: UUID
    let path: String
    let board: String
    let modifiedAt: Date
    var thumbnailData: Data?
    var thumbnailImage: NSImage? // decoded from thumbnailData; not persisted
    /// The image's own sidecar, of whichever family wrote it. Nil when it has
    /// none, or one no family decodes.
    var sidecar: AnySidecar?
    /// Lightroom-style cull verdict, persisted as an xattr on the file (see ``GalleryCulling``).
    var flag: PickFlag?
    /// 0–5 star rating, persisted as an xattr on the file.
    var rating: Int = 0
    /// The lowercased search haystack, built once when the item is constructed
    /// (the scan funnel) so an active search does zero per-item string building.
    let searchHaystack: String

    var url: URL {
        URL(fileURLWithPath: path)
    }

    /// Deliberately not `url.lastPathComponent`: `url` is computed, so that built a
    /// fresh `URL` per access. `modelFamily` calls this for every gallery item on
    /// every layout pass, which made URL parsing the hottest frame in a window resize.
    nonisolated var filename: String {
        (path as NSString).lastPathComponent
    }

    /// Which model family produced this image, used to filter the gallery to the
    /// picked model: the family its file name says (``ModelFamily/galleryFilePrefix``),
    /// else Flux. A SeedVR2 upscale isn't a picker family, so it takes its source's
    /// family, and sits in the same filtered view and board as the image it was made from.
    nonisolated var modelFamily: ModelFamily {
        let name = filename.lowercased()
        guard let upscalePrefix = ModelFamily.seedvr2.galleryFilePrefix, name.hasPrefix(upscalePrefix) else {
            return ModelFamily(galleryFileName: name)
        }
        // Prefer the source the sidecar carries: definitive, and right even for an
        // upscale of an upscale, whose source file is itself "seedvr2_…".
        guard case let .seedVR2(upscale) = sidecar else { return .flux }
        if let source = AnySidecar.seedVR2(upscale).replayTarget {
            return source.family.modelFamily
        }
        // A sidecar from before upscales carried their source: the source's file name.
        return ModelFamily(galleryFileName: (upscale.sourcePath as NSString).lastPathComponent.lowercased())
    }
}

extension GalleryItem {
    /// What Remix and Apply Settings load for this image, filed under the board
    /// the image is in now: the sidecar may predate boards, or name one the image
    /// was moved out of.
    var replaySidecar: AnySidecar? {
        sidecar?.replay(onBoard: board)
    }
}

/// Manages the image gallery by scanning the output directory for image files.
///
/// The gallery is filesystem-driven: ``scan(outputDir:)`` enumerates the output directory and
/// updates ``items`` accordingly. Thumbnails are generated lazily on demand via
/// ``loadThumbnail(for:)``. Sidecar `.json` files are read alongside each image to populate
/// metadata shown in the gallery detail view.
@Observable
@MainActor
final class GalleryStore {
    private static let imageExtensions = Set(["png", "jpg", "jpeg", "webp"])

    var items: [GalleryItem] = []
    var boards: [String] = []
    /// Goes up whenever a flag or rating changes, an undo included, so views
    /// holding a copy of an item (the preview) know to read it again. `GalleryItem`'s `==`
    /// compares ids only, so watching `items` would miss it.
    private(set) var cullRevision = 0
    var selectedBoard: String = "All"
    private(set) var isScanning: Bool = false
    private var scanGeneration = 0
    /// The pending ``scheduleScan(outputDir:delay:)``.
    @ObservationIgnored private var scheduledScan: Task<Void, Never>?
    /// Set when a deletion fails; cleared by the next successful delete operation.
    /// Observed by ``GenerationGalleryView`` to display an alert.
    var deleteError: String?
    /// Set when a metadata strip fails. Observed by ``GenerationGalleryView``.
    var stripError: String?
    /// Set when undoing a strip can't put an original back.
    var unstripError: String?
    /// Set when moving an image to another board fails, or is refused because the
    /// board already holds a file with the same name. Observed by ``GenerationGalleryView``.
    var moveError: String?
    /// Absolute paths currently attached to an img2img / edit drop area. Any
    /// operation that would move, rename away, or delete one of these would
    /// rug-pull a queued or future generation, so they are protected — such
    /// operations are refused and surface ``lockError``. Kept in sync by
    /// ``ContentView`` from the live params-panel state.
    var lockedPaths: Set<String> = []
    /// Set when an operation is refused because it targets a protected image —
    /// one attached to an img2img / edit drop area (see ``lockedPaths``), or one
    /// flagged as a pick (deletion only). Distinct from ``deleteError``: this is an
    /// intentional block, not a failure. Observed by ``GenerationGalleryView``.
    var lockError: String?
    /// The active profile's thumbnail cache folder. Copied into each background
    /// task when it starts, so work for a previous profile stays in its folder.
    private(set) var thumbnailDirectory: URL = ThumbnailCache.rootDirectory

    var displayedItems: [GalleryItem] {
        if selectedBoard == "All" {
            return items
        }
        return items.filter { $0.board == selectedBoard }
    }

    /// Points the gallery at a profile's thumbnail folder and drops everything
    /// from the previous library. Bumping ``scanGeneration`` discards a scan of
    /// the old library that is still in flight. `preservingLocks` is for a folder
    /// change within the same profile: the form state — and so what's attached —
    /// is unchanged, and ContentView only re-syncs the locks when it appears.
    func activate(thumbnailDirectory: URL, preservingLocks: Bool = false) {
        self.thumbnailDirectory = thumbnailDirectory
        // A scheduled scan hasn't started, so the generation bump can't discard it.
        scheduledScan?.cancel()
        scanGeneration += 1
        items = []
        boards = []
        selectedBoard = "All"
        if !preservingLocks {
            lockedPaths = []
        }
        isScanning = false
        deleteError = nil
        stripError = nil
        unstripError = nil
        lockError = nil
    }

    /// Scans after `delay`, unless another call reschedules first: the scan then
    /// waits for that call's delay instead. Images that land together cost one
    /// scan. Other callers want the result now and call ``scan(outputDir:)``.
    func scheduleScan(outputDir: String, delay: Duration = .milliseconds(250)) {
        scheduledScan?.cancel()
        scheduledScan = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.scan(outputDir: outputDir)
        }
    }

    func scan(outputDir: String) {
        guard !outputDir.isEmpty else { return }
        isScanning = true
        scanGeneration += 1
        let myGeneration = scanGeneration
        let exts = Self.imageExtensions
        let thumbs = thumbnailDirectory
        // Snapshot existing items so the detached task can preserve UUIDs and cached thumbnails.
        let existing = Dictionary(uniqueKeysWithValues: items.map { ($0.path, $0) })
        let startRevision = cullRevision
        Task.detached(priority: .userInitiated) {
            let found = scanDirectory(outputDir, imageExtensions: exts, existing: existing)
            // Folders are first-class boards even when empty, so list subdirectories
            // directly rather than deriving boards solely from the images found.
            let folders = scanBoardFolders(outputDir)
            // Safety net for files deleted outside the app (Finder, scripts).
            // A missing root (unplugged drive) scans as empty — sweeping then
            // would wipe every thumbnail, so leave the cache alone.
            if FileManager.default.fileExists(atPath: outputDir) {
                ThumbnailCache.sweep(validPaths: Set(found.map(\.path)), in: thumbs)
            }
            await MainActor.run { [weak self] in
                guard let self, self.scanGeneration == myGeneration else { return }
                // A flag or rating set while the scan ran (a keypress, an undo) may
                // be newer than what the scan read; read those from disk again.
                self.items = self.cullRevision == startRevision ? found : found.map { item in
                    var item = item
                    item.flag = GalleryCulling.readFlag(path: item.path)
                    item.rating = GalleryCulling.readRating(path: item.path)
                    return item
                }
                self.boards = Array(Set(found.map(\.board) + folders)).sorted(using: .localizedStandard)
                self.isScanning = false
                // Proactively load thumbnails for items new to this scan.
                for item in found where existing[item.path] == nil {
                    self.loadThumbnail(for: item)
                }
            }
        }
    }

    func loadThumbnail(for item: GalleryItem) {
        guard item.thumbnailImage == nil else { return }
        let path = item.path
        let existingData = item.thumbnailData
        let thumbs = thumbnailDirectory
        Task.detached(priority: .background) {
            let thumbnailData: Data?
            if let data = existingData {
                thumbnailData = data
            } else if let cached = ThumbnailCache.read(for: path, in: thumbs) {
                thumbnailData = cached
            } else {
                guard let generated = ThumbnailCache.makeThumbnailData(forSourcePath: path) else { return }
                ThumbnailCache.store(data: generated, for: path, in: thumbs)
                thumbnailData = generated
            }
            let nsImage = thumbnailData.flatMap { NSImage(data: $0) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let idx = self.items.firstIndex(where: { $0.path == path }) {
                    self.items[idx].thumbnailData = thumbnailData
                    self.items[idx].thumbnailImage = nsImage
                }
            }
        }
    }

    // MARK: - Culling (pick/reject flags + star ratings)

    /// Sets (or clears, with `nil`) the pick/reject flag for an item. The xattr write
    /// is the source of truth; the in-memory item is updated optimistically so the grid
    /// and preview reflect the change without waiting for a rescan.
    func setFlag(_ flag: PickFlag?, for item: GalleryItem) {
        GalleryCulling.writeFlag(flag, path: item.path)
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx].flag = flag
        }
        cullRevision += 1
    }

    /// Sets the 0–5 star rating for an item (0 clears it), persisting to xattr and
    /// updating the in-memory item optimistically.
    func setRating(_ rating: Int, for item: GalleryItem) {
        let clamped = min(5, max(0, rating))
        GalleryCulling.writeRating(clamped, path: item.path)
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx].rating = clamped
        }
        cullRevision += 1
    }

    /// Sets (or clears) `flag` on every one of `targets` as one step that Edit ▸
    /// Undo takes back. Images that already have it are left out, and when none
    /// change nothing is registered.
    func setFlag(_ flag: PickFlag?, for targets: [GalleryItem], undoManager: UndoManager?) {
        let changing = targets.filter { $0.flag != flag }
        guard !changing.isEmpty else { return }
        let before = changing.map { (path: $0.path, flag: $0.flag) }
        for item in changing {
            setFlag(flag, for: item)
        }
        UndoRegistration.register(
            undoManager, name: undoName(for: flag),
            undo: { [weak self] in self?.applyFlags(before) },
            redo: { [weak self] in self?.applyFlags(before.map { (path: $0.path, flag: flag) }) }
        )
    }

    /// Sets `rating` on every one of `targets` as one step that Edit ▸ Undo takes
    /// back, leaving out images that already have it.
    func setRating(_ rating: Int, for targets: [GalleryItem], undoManager: UndoManager?) {
        let clamped = min(5, max(0, rating))
        let changing = targets.filter { $0.rating != clamped }
        guard !changing.isEmpty else { return }
        let before = changing.map { (path: $0.path, rating: $0.rating) }
        for item in changing {
            setRating(clamped, for: item)
        }
        UndoRegistration.register(
            undoManager, name: String(localized: "Set Rating", comment: "Undo action name: a star rating change"),
            undo: { [weak self] in self?.applyRatings(before) },
            redo: { [weak self] in self?.applyRatings(before.map { (path: $0.path, rating: clamped) }) }
        )
    }

    private func undoName(for flag: PickFlag?) -> String {
        switch flag {
        case .pick: String(localized: "Flag as Pick", comment: "Flags images as picks: a command, also its Edit ▸ Undo action name")
        case .reject: String(localized: "Reject", comment: "Flags images as rejects: a command, also its Edit ▸ Undo action name")
        case nil: String(localized: "Remove Flag", comment: "Undo action name: clearing pick or reject flags")
        }
    }

    /// Writes each path's flag, found by path: a rescan since the change gives
    /// items new ids.
    private func applyFlags(_ flags: [(path: String, flag: PickFlag?)]) {
        for (path, flag) in flags {
            GalleryCulling.writeFlag(flag, path: path)
            if let idx = items.firstIndex(where: { $0.path == path }) {
                items[idx].flag = flag
            }
        }
        cullRevision += 1
    }

    private func applyRatings(_ ratings: [(path: String, rating: Int)]) {
        for (path, rating) in ratings {
            GalleryCulling.writeRating(rating, path: path)
            if let idx = items.firstIndex(where: { $0.path == path }) {
                items[idx].rating = rating
            }
        }
        cullRevision += 1
    }

    /// Every reject-flagged image in the given model family, across all boards —
    /// the target set for "delete all rejects in one pass".
    func rejectedItems(modelFamily: ModelFamily) -> [GalleryItem] {
        // Flag first: it's a stored enum, while `modelFamily` parses the filename.
        items.filter { $0.flag == .reject && $0.modelFamily == modelFamily }
    }

    /// Count only, for the affordances that just need "how many" — the views read this
    /// several times per `body`, and building the array each time showed up in resize
    /// profiles.
    func rejectedCount(modelFamily: ModelFamily) -> Int {
        items.reduce(into: 0) { total, item in
            if item.flag == .reject, item.modelFamily == modelFamily {
                total += 1
            }
        }
    }
}

// MARK: - Free function (nonisolated, safe to call from Task.detached)

nonisolated private func scanDirectory(
    _ outputDir: String,
    imageExtensions: Set<String>,
    existing: [String: GalleryItem] = [:]
) -> [GalleryItem] {
    let root = URL(fileURLWithPath: outputDir)
    guard let enumerator = FileManager.default.enumerator(
        at: root,
        includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
        options: [.skipsHiddenFiles]
    ) else { return [] }

    var result: [GalleryItem] = []
    for case let url as URL in enumerator {
        let ext = url.pathExtension.lowercased()
        guard imageExtensions.contains(ext),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
        let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast

        let relativePath = String(url.path.dropFirst(root.path.count + 1))
        let components = relativePath.split(separator: "/")
        let board = components.count > 1 ? String(components[0]) : "Default"

        let prior = existing[url.path]
        let sidecar: AnySidecar? = if let prior, prior.modifiedAt == modDate, prior.sidecar != nil {
            // Unchanged file already carrying sidecar metadata: skip the JSON re-read.
            // Rescans fire after every completed image, so this is the hot path.
            prior.sidecar
        } else {
            // New or changed file — or one whose sidecar hadn't landed yet when last
            // scanned (batch sidecars are written just after the PNG), so retry the read.
            AnySidecar.read(forImageAt: url.path)
        }
        // Flags/ratings live in xattrs and never change the file's mtime, so the
        // mtime-based skip above can't be used for them — read them fresh each scan.
        // These are lightweight syscalls (no file open), so the cost is negligible.
        result.append(GalleryItem(
            id: prior?.id ?? UUID(), path: url.path, board: board,
            modifiedAt: modDate, thumbnailData: prior?.thumbnailData,
            thumbnailImage: prior?.thumbnailImage,
            sidecar: sidecar,
            flag: GalleryCulling.readFlag(path: url.path),
            rating: GalleryCulling.readRating(path: url.path),
            searchHaystack: GallerySearch.haystack(
                filename: (url.path as NSString).lastPathComponent, sidecar: sidecar
            )
        ))
    }
    return result.sorted { $0.modifiedAt > $1.modifiedAt }
}

/// Lists the top-level subdirectories of the output directory. Each becomes a board,
/// so empty folders remain visible in the gallery instead of silently disappearing.
nonisolated private func scanBoardFolders(_ outputDir: String) -> [String] {
    let root = URL(fileURLWithPath: outputDir)
    guard let contents = try? FileManager.default.contentsOfDirectory(
        at: root,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    ) else { return [] }
    return contents.compactMap { url in
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }
        return url.lastPathComponent
    }
}
