import Foundation

/// One gallery file or folder moved to the Trash, with where it came from, so
/// ``GalleryTrash/restore(_:)`` can put it back. An image's settings sidecar
/// travels with it.
nonisolated struct TrashedItem: Equatable, Sendable {
    nonisolated struct File: Equatable, Sendable {
        let original: URL
        let trashed: URL
    }

    let original: URL
    let trashed: URL
    var sidecar: File?
    /// A whole board's folder, not one image.
    var isFolder = false
}

/// The image paths a set of ``TrashedItem``s covers: its images, and every
/// image under its folders.
nonisolated struct TrashedPaths: Equatable, Sendable {
    let images: Set<String>
    /// Folder paths, each ending in `/`.
    let folders: [String]

    init(_ trashed: [TrashedItem]) {
        images = Set(trashed.filter { !$0.isFolder }.map(\.original.path))
        folders = trashed.filter(\.isFolder).map { $0.original.path + "/" }
    }

    /// Images by path, no folders: where a move left them.
    init(images: [String]) {
        self.images = Set(images)
        folders = []
    }

    func covers(_ path: String) -> Bool {
        images.contains(path) || folders.contains { path.hasPrefix($0) }
    }
}

/// What ``GalleryTrash/restore(_:)`` put back, and the names it could not.
nonisolated struct GalleryRestoreResult: Equatable, Sendable {
    var restored: [TrashedItem] = []
    var failures: [String] = []
}

/// The unstripped original of an image whose metadata was stripped, kept in the
/// Trash so the strip can be undone.
nonisolated struct StrippedImage: Equatable, Sendable {
    let path: String
    let original: URL
    /// The stripped file's file number (inode), so an undo replaces that file
    /// and never one that has taken its name since.
    let fileNumber: Int
}

/// Moves gallery images and folders to the Trash and back. The Trash call is
/// injectable so tests can stand a temp folder in for it.
nonisolated enum GalleryTrash {
    typealias Mover = (URL) throws -> URL

    /// Moves an image to the Trash, then its sidecar if it has one. When the image
    /// cannot be moved, the sidecar stays put: a kept image keeps its settings. A
    /// sidecar that fails to follow is left behind, as the old permanent delete did.
    static func trashImage(_ image: URL, using trash: Mover = systemTrash) throws -> TrashedItem {
        let trashedImage = try trash(image)
        var item = TrashedItem(original: image, trashed: trashedImage)
        let sidecar = MetadataSidecar.sidecarURL(for: image.path)
        if FileManager.default.fileExists(atPath: sidecar.path), let trashedSidecar = try? trash(sidecar) {
            item.sidecar = TrashedItem.File(original: sidecar, trashed: trashedSidecar)
        }
        return item
    }

    /// Moves a whole folder to the Trash.
    static func trashFolder(_ folder: URL, using trash: Mover = systemTrashFolder) throws -> TrashedItem {
        try TrashedItem(original: folder, trashed: trash(folder), isFolder: true)
    }

    /// Puts a copy of `file` in the Trash under the file's own name and leaves
    /// `file` where it is. Returns where the copy landed. The copy is made in a
    /// hidden folder next to the file, so it goes to that volume's Trash. The
    /// copy doesn't take a locked file's lock, which would keep it in the hidden
    /// folder or the Trash; `file` itself stays as it is.
    static func trashCopy(of file: URL, using trash: Mover = systemTrash) throws -> URL {
        let fm = FileManager.default
        let holder = file.deletingLastPathComponent()
            .appendingPathComponent(".original-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: holder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: holder) }
        let copy = holder.appendingPathComponent(file.lastPathComponent)
        try fm.copyItem(at: file, to: copy)
        guard ImageMetadataWriter.clearLock(at: copy.path) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: copy.path])
        }
        return try trash(copy)
    }

    /// Moves each item back to where it was, recreating its folder if needed.
    /// Names that could not come back are in `failures`: the name is taken again,
    /// or the item is no longer in the Trash. Those stay where they are. When
    /// another file has taken the sidecar's name, the image stays in the Trash too:
    /// that file would otherwise be read as the restored image's settings. A
    /// sidecar missing from the Trash is reported; its image still comes back.
    static func restore(_ items: [TrashedItem]) -> GalleryRestoreResult {
        let fm = FileManager.default
        var result = GalleryRestoreResult()
        for item in items {
            if let sidecar = item.sidecar, fm.fileExists(atPath: sidecar.original.path) {
                result.failures.append(item.original.lastPathComponent)
                continue
            }
            guard move(item.trashed, to: item.original, fm: fm) else {
                result.failures.append(item.original.lastPathComponent)
                continue
            }
            result.restored.append(item)
            if let sidecar = item.sidecar, !move(sidecar.trashed, to: sidecar.original, fm: fm) {
                result.failures.append(sidecar.original.lastPathComponent)
            }
        }
        return result
    }

    /// The file number (inode) of the file at `path`, or nil when there is none.
    static func fileNumber(of path: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.systemFileNumber] as? Int
    }

    /// Puts each stripped image's original back over the stripped file. The
    /// file's current flag and rating carry over, as a strip carries them.
    /// Returns the ones that came back, and the names that could not: the
    /// original is no longer in the Trash, or the stripped file is gone or has
    /// been replaced since (another file at that path is never overwritten).
    static func unstrip(_ images: [StrippedImage]) -> (restored: [StrippedImage], failures: [String]) {
        let fm = FileManager.default
        var restored: [StrippedImage] = []
        var failures: [String] = []
        for image in images {
            let url = URL(fileURLWithPath: image.path)
            guard fm.fileExists(atPath: image.original.path),
                  fileNumber(of: image.path) == image.fileNumber else {
                failures.append(url.lastPathComponent)
                continue
            }
            let flag = GalleryCulling.readFlag(path: image.path)
            let rating = GalleryCulling.readRating(path: image.path)
            do {
                _ = try fm.replaceItemAt(url, withItemAt: image.original)
                GalleryCulling.writeFlag(flag, path: image.path)
                GalleryCulling.writeRating(rating, path: image.path)
                restored.append(image)
            } catch {
                failures.append(url.lastPathComponent)
            }
        }
        return (restored, failures)
    }

    /// `FileManager.trashItem`, returning where the item landed. Waits for a
    /// metadata rewrite of the file to finish (``ImageFileLock``), which would
    /// otherwise put it back.
    static func systemTrash(_ url: URL) throws -> URL {
        try ImageFileLock.withLock(path: url.path) {
            var resulting: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
            return (resulting as URL?) ?? url
        }
    }

    /// `FileManager.trashItem` for a folder, holding every file's lock
    /// (``ImageFileLock/withAllLocks(_:)``): a rewrite of an image inside it
    /// stages its new contents beside the image, and that copy must not go to the
    /// Trash with the folder, to come back with it on a restore.
    static func systemTrashFolder(_ url: URL) throws -> URL {
        try ImageFileLock.withAllLocks {
            var resulting: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
            return (resulting as URL?) ?? url
        }
    }

    private static func move(_ from: URL, to dest: URL, fm: FileManager) -> Bool {
        guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: dest.path) else { return false }
        do {
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: from, to: dest)
            return true
        } catch {
            return false
        }
    }
}

nonisolated extension GalleryTrash {
    /// What becomes of an image's copy in the Trash when Remove Prompt and Settings
    /// failed on it, from the file numbers at its path before and after.
    enum FailedStripCopy: Equatable {
        /// The image is still in place, so the copy is clutter.
        case discard
        /// Another file is at the path, which may not be the image: the copy stays.
        case keep
        /// The path is empty, as a replace that moved the image aside and couldn't put
        /// it back leaves it: the copy is the only one, and the alert says so.
        case onlyCopy
    }

    static func failedStripCopy(before: Int?, now: Int?) -> FailedStripCopy {
        if before != nil, now == before {
            return .discard
        }
        return now == nil ? .onlyCopy : .keep
    }
}
