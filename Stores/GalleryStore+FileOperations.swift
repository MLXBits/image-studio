import Foundation

// MARK: - File operations
//
// Moving, trashing and stripping gallery images and boards on disk, and the guards
// that refuse to delete an image attached to a drop area or marked as a pick.

extension GalleryStore {
    // MARK: - deletion guards (img2img lock + approved picks)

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

    /// Moves an image and its sidecar to the Trash. Returns what moved, for undo.
    @discardableResult
    func delete(_ item: GalleryItem, outputDir: String) -> [TrashedItem] {
        if lockedPaths.contains(item.path) {
            refusal = GalleryMessages.inDropArea(item.filename)
            return []
        }
        // A pick is a keep decision: deleting it takes an explicit un-flag first.
        if isPick(item) {
            refusal = GalleryMessages.isPick(item.filename)
            return []
        }
        var trashed: [TrashedItem] = []
        do {
            try trashed.append(GalleryTrash.trashImage(URL(fileURLWithPath: item.path)))
            ThumbnailCache.purge(path: item.path, in: thumbnailDirectory)
        } catch {
            alert = GalleryMessages.trashFailed([item.url], error: error)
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
            alert = GalleryMessages.putBackFailed(result.failures)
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
            refusal = GalleryMessages.folder(board, holdsSource: name)
            return []
        }
        // Same for an approved pick inside it: the folder delete would take it
        // along, so block until the flag is cleared. Read the flags on disk rather
        // than trusting `items`, which misses images added since the last scan.
        if let pick = Self.pickName(under: dir) {
            refusal = GalleryMessages.folder(board, holdsPick: pick)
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
            alert = GalleryMessages.trashFailed([dir], error: error)
        }
        scan(outputDir: outputDir)
        return trashed
    }

    /// Makes an empty folder (board) in the library. False, with an alert, when the
    /// name is refused or the folder can't be made.
    @discardableResult
    func createBoard(_ name: String, outputDir: String) -> Bool {
        guard !outputDir.isEmpty, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if let problem = BoardName.problem(name) {
            alert = GalleryMessages.createFailed(problem)
            return false
        }
        if BoardName.isReserved(name) {
            alert = GalleryMessages.createFailed(GalleryMessages.renameToDefault)
            return false
        }
        let dir = URL(fileURLWithPath: outputDir).appendingPathComponent(name)
        do {
            // Not intermediate: an existing folder throws, case-insensitively on a
            // case-insensitive volume, and a taken name must not pass as made.
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        } catch {
            let taken = (error as NSError).code == NSFileWriteFileExistsError
            let reason = taken
                ? String(localized: "A folder with that name already exists.", comment: "New folder refused")
                : AppAlert.reason(error) ?? String(localized: "The folder wasn't made.", comment: "New folder failed")
            alert = GalleryMessages.createFailed(reason, folder: dir)
            return false
        }
        scan(outputDir: outputDir)
        return true
    }

    /// Whether the folder was renamed; a failure sets ``alert``.
    @discardableResult
    func renameBoard(_ oldName: String, to newName: String, outputDir: String) -> Bool {
        guard oldName != "Default", !newName.trimmingCharacters(in: .whitespaces).isEmpty,
              newName != oldName else { return false }
        if let problem = BoardName.problem(newName) {
            alert = GalleryMessages.renameFailed(problem)
            return false
        }
        if BoardName.isReserved(newName) {
            alert = GalleryMessages.renameFailed(GalleryMessages.renameToDefault)
            return false
        }
        let outputURL = URL(fileURLWithPath: outputDir)
        let oldDir = outputURL.appendingPathComponent(oldName)
        let newDir = outputURL.appendingPathComponent(newName)
        // Renaming moves every file under the board to a new path, which would
        // rug-pull an attached img2img source living here.
        if let name = lockedName(under: oldDir) {
            refusal = GalleryMessages.folder(oldName, holdsSource: name)
            return false
        }
        defer { scan(outputDir: outputDir) }
        do {
            // Holding every file's lock, as a folder's trash does (``GalleryTrash/systemTrashFolder(_:)``).
            try ImageFileLock.withAllLocks {
                try FileManager.default.moveItem(at: oldDir, to: newDir)
            }
        } catch {
            alert = GalleryMessages.renameFailed(
                AppAlert.reason(error) ?? String(localized: "The folder kept its name.", comment: "Rename failed"),
                folder: oldDir
            )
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
        var failures: [(file: URL, error: Error)] = []
        for move in moves {
            if lockedPaths.contains(move.from.path) {
                locked.append(move.from.lastPathComponent)
                continue
            }
            do {
                try Self.moveImageWithSidecar(move.from, to: move.to.deletingLastPathComponent())
                done.append(move)
            } catch {
                failures.append((move.from, error))
            }
        }
        // Cache is keyed by absolute path; the moved files regenerate under their new keys.
        ThumbnailCache.purge(paths: done.map(\.from.path), in: thumbnailDirectory)
        if !failures.isEmpty {
            alert = GalleryMessages.moveFailed(failures)
        }
        // One image gets the specific message, with what to do about it.
        if moves.count == 1, let name = locked.first {
            refusal = GalleryMessages.inDropArea(name)
        } else if !locked.isEmpty {
            refusal = GalleryMessages.kept(inDropArea: locked.count, picks: 0)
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
        let pickPaths = Set(items.filter { $0.flag == .pick }.map(\.path))
        let locked = paths.filter { lockedPaths.contains($0) }
        let picked = paths.filter {
            !lockedPaths.contains($0) && (pickPaths.contains($0) || GalleryCulling.readFlag(path: $0) == .pick)
        }
        let skipped = Set(locked + picked)
        var failures: [URL] = []
        var firstError: Error?
        var trashed: [TrashedItem] = []
        for path in paths where !skipped.contains(path) {
            let url = URL(fileURLWithPath: path)
            do {
                try trashed.append(GalleryTrash.trashImage(url))
            } catch {
                failures.append(url)
                firstError = firstError ?? error
            }
        }
        ThumbnailCache.purge(paths: trashed.map(\.original.path), in: thumbnailDirectory)
        if !failures.isEmpty {
            alert = GalleryMessages.trashFailed(failures, error: firstError)
        }
        // One image gets the specific message, with what to do about it.
        let name = { (path: String) in (path as NSString).lastPathComponent }
        if paths.count == 1, let path = locked.first {
            refusal = GalleryMessages.inDropArea(name(path))
        } else if paths.count == 1, let path = picked.first {
            refusal = GalleryMessages.isPick(name(path))
        } else if let kept = GalleryMessages.kept(inDropArea: locked.count, picks: picked.count) {
            refusal = kept
        }
        scan(outputDir: outputDir)
        return trashed
    }

    /// Removes the prompt and settings embedded in the image files, in place,
    /// and keeps the AI-generated tag. The pixel data and the app's sidecar
    /// `.json` are left untouched, so Remix / Apply Settings still work — only
    /// the shareable file is sanitized. The file's modification date is
    /// preserved so gallery ordering does not shift.
    /// With `keepingOriginals`, a copy of each original goes to the Trash first,
    /// and an image whose copy can't go there (a volume without a Trash) is left
    /// as it is and listed in `unkept`, for the caller to offer the removal without
    /// undo. Returns the images cleaned, for undo. Failures set ``alert``.
    @discardableResult
    func stripMetadata(from items: [GalleryItem], keepingOriginals: Bool = true) -> GalleryStripResult {
        var failures: [URL] = []
        var inTrash: [URL] = []
        var result = GalleryStripResult()
        for item in items {
            let before = GalleryTrash.fileNumber(of: item.path)
            var original: URL?
            if keepingOriginals {
                guard let copy = try? GalleryTrash.trashCopy(of: item.url) else {
                    result.unkept.append(item)
                    continue
                }
                original = copy
            }
            guard stripImageMetadata(atPath: item.path) else {
                failures.append(item.url)
                // Nothing was stripped, so the copy in the Trash is just clutter, if the image is
                // still in place. A replace that moved it aside and couldn't put it back leaves the
                // copy as the only one the user can find, so it stays in the Trash.
                if let original {
                    if before != nil, GalleryTrash.fileNumber(of: item.path) == before {
                        try? FileManager.default.removeItem(at: original)
                    } else {
                        inTrash.append(item.url)
                    }
                }
                continue
            }
            result.strippedCount += 1
            if let original, let number = GalleryTrash.fileNumber(of: item.path) {
                result.stripped.append(StrippedImage(path: item.path, original: original, fileNumber: number))
            }
        }
        if !failures.isEmpty {
            alert = GalleryMessages.stripFailed(failures, inTrash: inTrash)
        }
        return result
    }

    /// Puts the originals of stripped images back (undo of a strip). Returns the
    /// ones that came back.
    @discardableResult
    func unstrip(_ images: [StrippedImage], outputDir: String) -> [StrippedImage] {
        let result = GalleryTrash.unstrip(images)
        if !result.failures.isEmpty {
            alert = GalleryMessages.unstripFailed(result.failures)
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
        // Waits for a metadata rewrite of the image (``ImageFileLock``), which would leave a copy behind.
        try ImageFileLock.withLock(path: image.path) {
            try FileManager.default.moveItem(at: image, to: dest)
        }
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
            String(
                localized: "The folder already has a file named \(name).",
                comment: "Move refused. The argument is a file name."
            )
        case let .sidecarLeftBehind(name):
            String(
                localized: "\(name) moved, but its settings file stayed in the old folder.",
                comment: "Move half done. The argument is a file name."
            )
        }
    }
}
