import Foundation

// MARK: - File operations
//
// Moving, trashing and stripping gallery images and boards on disk, and the guards
// that refuse to delete an image attached to a drop area or marked as a pick.

extension GalleryStore {
    // MARK: - deletion guards (img2img lock + approved picks)

    /// Standard "this image is attached to a drop area" message for a single file.
    private func lockMessage(_ name: String) -> String {
        "\(name) is in use as an img2img source. Clear it from the drop area first."
    }

    /// Standard message when a batch operation skips some attached sources.
    private func lockMessage(skipped: [String]) -> String {
        "Skipped \(skipped.count) image\(skipped.count == 1 ? "" : "s") in use "
            + "as an img2img source: \(skipped.joined(separator: ", "))"
    }

    /// Filename of an attached img2img source living under `dir`, if any. Used to
    /// block folder-wide operations (delete/rename) that would take the source with them.
    private func lockedName(under dir: URL) -> String? {
        let prefix = dir.path.hasSuffix("/") ? dir.path : dir.path + "/"
        return lockedPaths.first { $0.hasPrefix(prefix) }
            .map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    /// Whether an image is approved (P) and so protected from deletion. The in-memory
    /// flag only refreshes on scan, so the xattr counts too — either one means approved.
    private func isPick(_ item: GalleryItem) -> Bool {
        item.flag == .pick || GalleryCulling.readFlag(path: item.path) == .pick
    }

    /// Standard "this image is approved" message for a single file.
    private func pickMessage(_ name: String) -> String {
        String(
            localized: "\(name) is flagged as a pick. Clear the flag (press P again) before moving it to the Trash.",
            comment: "Refusal. The argument is an image file name."
        )
    }

    /// Standard message when a batch deletion skips some approved images.
    private func pickMessage(skipped: [String]) -> String {
        "Skipped \(skipped.count) image\(skipped.count == 1 ? "" : "s") flagged "
            + "as a pick: \(skipped.joined(separator: ", "))"
    }

    /// Moves an image and its sidecar to the Trash. Returns what moved, for undo.
    @discardableResult
    func delete(_ item: GalleryItem, outputDir: String) -> [TrashedItem] {
        if lockedPaths.contains(item.path) {
            lockError = lockMessage(item.filename)
            return []
        }
        // A pick is a keep decision: deleting it takes an explicit un-flag first.
        if isPick(item) {
            lockError = pickMessage(item.filename)
            return []
        }
        var trashed: [TrashedItem] = []
        do {
            try trashed.append(GalleryTrash.trashImage(URL(fileURLWithPath: item.path)))
            ThumbnailCache.purge(path: item.path, in: thumbnailDirectory)
        } catch {
            deleteError = "Could not move \(item.filename) to the Trash: \(error.localizedDescription)"
        }
        scan(outputDir: outputDir)
        return trashed
    }

    /// Puts trashed images or folders back where they were (undo of a delete).
    /// Returns the ones that came back.
    @discardableResult
    func restore(_ trashed: [TrashedItem], outputDir: String) -> [TrashedItem] {
        let result = GalleryTrash.restore(trashed)
        if !result.failures.isEmpty {
            moveError = "Could not put back from the Trash: \(result.failures.joined(separator: ", ")). "
                + "A file has taken its name (or its settings file's name) since, or it is no longer in the Trash."
        }
        scan(outputDir: outputDir)
        return result.restored
    }

    /// Moves to the Trash again what an undo put back (Redo of a delete). The
    /// first delete's guards apply again, so an image flagged as a pick or put in
    /// a drop area since stays. Returns what moved, for undo.
    func trashAgain(_ restored: [TrashedItem], outputDir: String) -> [TrashedItem] {
        var trashed: [TrashedItem] = []
        for folder in restored where folder.isFolder {
            // A board's folder is always directly under the library, named as the board.
            trashed += deleteBoard(folder.original.lastPathComponent, outputDir: outputDir)
        }
        let images = restored.filter { !$0.isFolder }.map(\.original.path)
        if !images.isEmpty {
            trashed += trashImages(atPaths: images, outputDir: outputDir)
        }
        return trashed
    }

    /// Moves a folder (board) and everything inside it to the Trash — images and
    /// sidecars alike. The "Default" board maps to the output root and is never
    /// deleted. Returns what moved, for undo.
    @discardableResult
    func deleteBoard(_ board: String, outputDir: String) -> [TrashedItem] {
        guard board != "Default" else { return [] }
        let dir = URL(fileURLWithPath: outputDir).appendingPathComponent(board)
        // Deleting the folder wholesale would take any attached img2img source
        // inside it down too, so block the whole delete if one lives here.
        if let name = lockedName(under: dir) {
            lockError = "\"\(board)\" contains \(name), which is in use as an "
                + "img2img source. Clear it from the drop area first."
            return []
        }
        // Same for an approved pick inside it: the folder delete would take it
        // along, so block until the flag is cleared. Read the flags on disk rather
        // than trusting `items`, which misses images added since the last scan.
        if let pick = Self.pickName(under: dir) {
            lockError = String(
                localized: """
                “\(board)” contains \(pick), which is flagged as a pick. \
                Clear the flag (press P again) before moving the folder to the Trash.
                """,
                comment: "Refusal. The arguments are a folder name and an image file name."
            )
            return []
        }
        // Purge cache entries for every image we know lives under this board
        // before the folder goes away. The post-scan sweep then catches any we
        // didn't know about (e.g., images added externally since the last scan).
        ThumbnailCache.purge(paths: items.filter { $0.board == board }.map(\.path), in: thumbnailDirectory)
        var trashed: [TrashedItem] = []
        do {
            try trashed.append(GalleryTrash.trashFolder(dir))
        } catch {
            deleteError = "Could not move folder \(board) to the Trash: \(error.localizedDescription)"
        }
        scan(outputDir: outputDir)
        return trashed
    }

    /// Whether the folder was renamed; a failure sets ``moveError``.
    @discardableResult
    func renameBoard(_ oldName: String, to newName: String, outputDir: String) -> Bool {
        guard oldName != "Default", !newName.trimmingCharacters(in: .whitespaces).isEmpty,
              newName != oldName else { return false }
        if let problem = BoardName.problem(newName) {
            moveError = "Could not rename \(oldName): \(problem)"
            return false
        }
        if newName == "Default" {
            moveError = "Could not rename \(oldName): “Default” is the library's own folder."
            return false
        }
        let outputURL = URL(fileURLWithPath: outputDir)
        let oldDir = outputURL.appendingPathComponent(oldName)
        let newDir = outputURL.appendingPathComponent(newName)
        // Renaming moves every file under the board to a new path, which would
        // rug-pull an attached img2img source living here.
        if let name = lockedName(under: oldDir) {
            lockError = "\"\(oldName)\" contains \(name), which is in use as an "
                + "img2img source. Clear it from the drop area first."
            return false
        }
        defer { scan(outputDir: outputDir) }
        do {
            try FileManager.default.moveItem(at: oldDir, to: newDir)
        } catch {
            moveError = "Could not rename \(oldName): \(error.localizedDescription)"
            return false
        }
        // Every image under the board changes path, so its cache key changes too.
        ThumbnailCache.purge(paths: items.filter { $0.board == oldName }.map(\.path), in: thumbnailDirectory)
        return true
    }

    /// Moves images and their sidecars into `board`. Images already there are
    /// skipped. Returns the moves made, for undo.
    @discardableResult
    func moveItems(_ items: [GalleryItem], toBoard board: String, outputDir: String) -> [GalleryMove] {
        let destDir = board == "Default"
            ? URL(fileURLWithPath: outputDir)
            : URL(fileURLWithPath: outputDir).appendingPathComponent(board)
        let moves = items.filter { $0.board != board }.map {
            GalleryMove(from: $0.url, to: destDir.appendingPathComponent($0.filename))
        }
        return perform(moves, outputDir: outputDir)
    }

    /// Moves each image and its sidecar from `from` to `to`. Skips images attached
    /// to a drop area: moving one changes its path and would rug-pull a queued or
    /// future generation. Returns the moves made.
    @discardableResult
    func perform(_ moves: [GalleryMove], outputDir: String) -> [GalleryMove] {
        var done: [GalleryMove] = []
        var locked: [String] = []
        var failures: [(name: String, error: Error)] = []
        for move in moves {
            if lockedPaths.contains(move.from.path) {
                locked.append(move.from.lastPathComponent)
                continue
            }
            do {
                try Self.moveImageWithSidecar(move.from, to: move.to.deletingLastPathComponent())
                done.append(move)
            } catch {
                failures.append((move.from.lastPathComponent, error))
            }
        }
        // Cache is keyed by absolute path; the moved files regenerate under their new keys.
        ThumbnailCache.purge(paths: done.map(\.from.path), in: thumbnailDirectory)
        // One image gets the specific message, with what to do about it.
        if moves.count == 1, let failure = failures.first {
            moveError = "Could not move \(failure.name): \(failure.error.localizedDescription)"
        } else if !failures.isEmpty {
            moveError = "Could not move:\n" + failures.map { "\($0.name): \($0.error.localizedDescription)" }
                .joined(separator: "\n")
        }
        if moves.count == 1, let name = locked.first {
            lockError = lockMessage(name)
        } else if !locked.isEmpty {
            lockError = lockMessage(skipped: locked)
        }
        scan(outputDir: outputDir)
        return done
    }

    /// Moves images and their sidecars to the Trash. Returns what moved, for undo.
    @discardableResult
    func deleteItems(_ items: [GalleryItem], outputDir: String) -> [TrashedItem] {
        trashImages(atPaths: items.map(\.path), outputDir: outputDir)
    }

    /// Moves the images at `paths` and their sidecars to the Trash. Skips images
    /// attached to an img2img/edit drop area (deleting them would rug-pull a
    /// queued or future generation) and images flagged as a pick, which are
    /// approved keeps. Takes paths, not items, so Redo works before the rescan
    /// that follows an undo has listed the restored images.
    private func trashImages(atPaths paths: [String], outputDir: String) -> [TrashedItem] {
        let name = { (path: String) in (path as NSString).lastPathComponent }
        let pickPaths = Set(items.filter { $0.flag == .pick }.map(\.path))
        let locked = paths.filter { lockedPaths.contains($0) }
        let picked = paths.filter {
            !lockedPaths.contains($0) && (pickPaths.contains($0) || GalleryCulling.readFlag(path: $0) == .pick)
        }
        let skipped = Set(locked + picked)
        var failures: [String] = []
        var trashed: [TrashedItem] = []
        for path in paths where !skipped.contains(path) {
            do {
                try trashed.append(GalleryTrash.trashImage(URL(fileURLWithPath: path)))
            } catch {
                failures.append(name(path))
            }
        }
        ThumbnailCache.purge(paths: trashed.map(\.original.path), in: thumbnailDirectory)
        if !failures.isEmpty {
            deleteError = "Could not move to the Trash: \(failures.joined(separator: ", "))"
        }
        var blocked: [String] = []
        if !locked.isEmpty {
            blocked.append(lockMessage(skipped: locked.map(name)))
        }
        if !picked.isEmpty {
            blocked.append(pickMessage(skipped: picked.map(name)))
        }
        if !blocked.isEmpty {
            lockError = blocked.joined(separator: "\n\n")
        }
        scan(outputDir: outputDir)
        return trashed
    }

    /// Removes embedded metadata (EXIF/IPTC/XMP, including mflux's prompt and
    /// generation-parameter comments) from the image files in place. The pixel
    /// data and the app's sidecar `.json` are left untouched, so Remix / Apply
    /// Settings still work — only the shareable file is sanitized. The file's
    /// modification date is preserved so gallery ordering does not shift.
    /// With `keepingOriginals`, a copy of each original goes to the Trash first,
    /// and an image whose copy can't go there (a volume without a Trash) is left
    /// as it is and listed in `unkept`, for the caller to offer a strip without
    /// undo. Returns the images stripped, for undo. Failures populate
    /// ``stripError`` for the caller to surface.
    @discardableResult
    func stripMetadata(from items: [GalleryItem], keepingOriginals: Bool = true) -> GalleryStripResult {
        var failures: [String] = []
        var result = GalleryStripResult()
        for item in items {
            var original: URL?
            if keepingOriginals {
                guard let copy = try? GalleryTrash.trashCopy(of: item.url) else {
                    result.unkept.append(item)
                    continue
                }
                original = copy
            }
            guard stripImageMetadata(atPath: item.path) else {
                failures.append(item.filename)
                // Nothing was stripped, so the copy in the Trash is just clutter.
                if let original {
                    try? FileManager.default.removeItem(at: original)
                }
                continue
            }
            result.strippedCount += 1
            if let original, let number = GalleryTrash.fileNumber(of: item.path) {
                result.stripped.append(StrippedImage(path: item.path, original: original, fileNumber: number))
            }
        }
        stripError = failures.isEmpty
            ? nil
            : "Could not strip metadata from: \(failures.joined(separator: ", "))"
        return result
    }

    /// Puts the originals of stripped images back (undo of a strip). Returns the
    /// ones that came back.
    @discardableResult
    func unstrip(_ images: [StrippedImage], outputDir: String) -> [StrippedImage] {
        let result = GalleryTrash.unstrip(images)
        if !result.failures.isEmpty {
            let names = result.failures.formatted(.list(type: .and))
            unstripError = String(
                localized: "\(names) stayed as stripped. The original is no longer in the Trash, or the image was moved or replaced since.",
                comment: "Undo Strip Metadata failed. The argument is a list of image file names."
            )
        }
        // The originals replace the files under the same paths, so their thumbnails stay valid.
        scan(outputDir: outputDir)
        return result.restored
    }
}

/// What ``GalleryStore/stripMetadata(from:keepingOriginals:)`` did.
struct GalleryStripResult {
    /// The images stripped with their originals in the Trash, for undo.
    var stripped: [StrippedImage] = []
    /// Every image stripped, with or without its original kept.
    var strippedCount = 0
    /// Images left unstripped because their original couldn't go to the Trash.
    var unkept: [GalleryItem] = []
}

/// One image moved between boards, by its full path before and after.
nonisolated struct GalleryMove: Equatable, Sendable {
    let from: URL
    let to: URL

    /// The move that takes it back.
    var reversed: Self {
        Self(from: to, to: from)
    }
}

// MARK: - Disk helpers

extension GalleryStore {
    /// Filename of the first file under `dir`, at any depth, whose on-disk flag marks it
    /// as a pick. Reads the xattrs directly, so it also sees files the last scan missed.
    nonisolated static func pickName(under dir: URL) -> String? {
        guard let files = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return nil }
        for case let url as URL in files {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            if GalleryCulling.readFlag(path: url.path) == .pick {
                return url.lastPathComponent
            }
        }
        return nil
    }

    /// Moves an image and its settings sidecar (if any) into `destDir` as one step. Refuses
    /// before touching anything when `destDir` already holds either filename, so an image
    /// never ends up with another image's settings. If the image moves but its sidecar
    /// cannot follow, the image is moved back; nothing is left half-moved unless that
    /// rollback fails too, which the thrown error says.
    nonisolated static func moveImageWithSidecar(_ image: URL, to destDir: URL) throws {
        let fm = FileManager.default
        let srcJson = MetadataSidecar.sidecarURL(for: image.path)
        let hasSidecar = fm.fileExists(atPath: srcJson.path)
        let dest = destDir.appendingPathComponent(image.lastPathComponent)
        let destJson = destDir.appendingPathComponent(srcJson.lastPathComponent)
        if fm.fileExists(atPath: dest.path) {
            throw GalleryMoveError.nameTaken(dest.lastPathComponent)
        }
        // A leftover sidecar at the destination would attach itself to the moved image.
        if fm.fileExists(atPath: destJson.path) {
            throw GalleryMoveError.nameTaken(destJson.lastPathComponent)
        }
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        try fm.moveItem(at: image, to: dest)
        guard hasSidecar else { return }
        do {
            try fm.moveItem(at: srcJson, to: destJson)
        } catch {
            do {
                try fm.moveItem(at: dest, to: image)
            } catch {
                throw GalleryMoveError.sidecarLeftBehind(dest.lastPathComponent)
            }
            throw error
        }
    }
}

/// Why ``GalleryStore/moveImageWithSidecar(_:to:)`` refused or failed a move.
nonisolated enum GalleryMoveError: LocalizedError, Equatable {
    /// The destination board already has a file with this name.
    case nameTaken(String)
    /// The image moved, its sidecar could not follow, and moving the image back failed too.
    case sidecarLeftBehind(String)

    var errorDescription: String? {
        switch self {
        case let .nameTaken(name):
            "the folder already contains \(name)"
        case let .sidecarLeftBehind(name):
            "\(name) moved, but its settings file stayed in the old folder"
        }
    }
}
