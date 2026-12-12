import Foundation
import os

// MARK: - Replacing an image's contents

nonisolated extension ImageMetadataWriter {
    private static let replaceLogger = Logger(subsystem: "com.mlxbits.image-studio", category: "ImageMetadataWriter")

    /// Puts `data` in place of the file's contents, keeping the file's extended
    /// attributes, permissions and dates. The new bytes go to a hidden sibling,
    /// readable by its owner only until it takes the file's metadata, then swap
    /// places with it in one step, so a reader never sees half a file. False when
    /// the file is gone by then: an image trashed meanwhile is not brought back.
    ///
    /// `fileNumber` is the file the write is for (default: the one at `path` now).
    /// The swap is checked after it happens: when the file it took the place of is
    /// another one, which something put at `path` since, it is swapped back and the
    /// write fails.
    ///
    /// A volume that cannot swap (exFAT, FAT, most SMB shares) moves the file aside,
    /// checks it is that one, and moves the new contents in only while `path` is
    /// free; a volume that can't promise even that leaves the file as it was. `swap`
    /// returns 0 or an `errno` code; tests pass one to force that path.
    static func replaceContents(
        of path: String, with data: Data, expecting fileNumber: Int? = nil,
        swap: (String, String) -> Int32 = { renamex_np($0, $1, UInt32(RENAME_SWAP)) == 0 ? 0 : errno }
    ) -> Bool {
        guard let expected = fileNumber ?? GalleryTrash.fileNumber(of: path) else {
            replaceLogger.warning("Left an image as it was: it is gone")
            return false
        }
        let url = URL(fileURLWithPath: path)
        let temp = url.deletingLastPathComponent()
            // Not named after the image: a name near the 255-byte limit would overflow.
            .appendingPathComponent(".metadata-\(UUID().uuidString)")
        // After a swap the sibling holds the old contents; after a move, nothing.
        // It may have taken a locked file's flags, which would keep it.
        var removeTemp = true
        defer {
            if removeTemp {
                _ = clearLock(at: temp.path)
                try? FileManager.default.removeItem(at: temp)
            }
        }
        guard writeOwnerOnly(data, to: temp.path) else {
            replaceLogger.warning("Could not write an image's new metadata: \(String(cString: strerror(errno)))")
            return false
        }
        // COPYFILE_STAT carries the modification date and mode; COPYFILE_METADATA
        // the extended attributes and ACL. It fails when the file is gone, and so
        // does the swap (ENOENT).
        guard copyfile(path, temp.path, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_STAT)) == 0 else {
            replaceLogger.warning("Left an image as it was: \(String(cString: strerror(errno)))")
            return false
        }
        // COPYFILE_STAT carries a locked file's flags too. A locked original
        // stays locked, and the swap below fails on it, as it should.
        guard clearLock(at: temp.path) else {
            replaceLogger.warning("Left an image as it was: \(String(cString: strerror(errno)))")
            return false
        }
        let swapError = swap(temp.path, path)
        if swapError == 0 {
            guard GalleryTrash.fileNumber(of: temp.path) != expected else { return true }
            // Another file took the image's place: give it its name back.
            if swap(temp.path, path) != 0 {
                removeTemp = false
                replaceLogger.error("Swapped an image's metadata into another file, and could not swap it back")
            } else {
                replaceLogger.warning("Left an image as it was: another file has taken its place")
            }
            return false
        }
        guard swapError == ENOTSUP || swapError == EINVAL else {
            replaceLogger.warning("Left an image as it was: \(String(cString: strerror(swapError)))")
            return false
        }
        replaceLogger.debug("This volume cannot swap files; moving the image aside to replace it")
        return replaceByMoving(path, with: temp.path, expecting: expected)
    }

    /// Writes `data` to a new file at `path`, readable and writable by its owner only.
    private static func writeOwnerOnly(_ data: Data, to path: String) -> Bool {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
            return true
        } catch {
            return false
        }
    }

    /// ``replaceContents(of:with:expecting:swap:)`` on a volume that can't swap:
    /// the file moves aside, and the new contents move in only if it was the
    /// expected one and `path` is still free. A file that is gone is not recreated.
    /// A volume that can't make a rename conditional is found out first, by moving
    /// `temp`, so the file is never moved aside there.
    private static func replaceByMoving(_ path: String, with temp: String, expecting expected: Int) -> Bool {
        let staged = temp + "-new"
        guard moveExclusively(temp, to: staged) else {
            replaceLogger.warning("Left an image as it was: this volume can't replace it safely")
            return false
        }
        var placed = false
        defer {
            if !placed {
                _ = clearLock(at: staged)
                unlink(staged)
            }
        }
        let aside = (path as NSString).deletingLastPathComponent + "/.metadata-old-\(UUID().uuidString)"
        guard rename(path, aside) == 0 else {
            replaceLogger.warning("Left an image as it was: it is gone, or could not be moved aside")
            return false
        }
        guard GalleryTrash.fileNumber(of: aside) == expected, moveExclusively(staged, to: path) else {
            replaceLogger.warning("Left an image as it was: another file has taken its place")
            if !moveExclusively(aside, to: path) {
                replaceLogger.error("Could not move an image back from \(aside, privacy: .private)")
            }
            return false
        }
        placed = true
        if unlink(aside) != 0 {
            replaceLogger.warning("Could not remove an image's old contents: \(String(cString: strerror(errno)))")
        }
        return true
    }

    /// Renames `from` to `to` only while `to` is free (`RENAME_EXCL`). False when
    /// `to` exists, or the volume can't make the rename conditional.
    private static func moveExclusively(_ from: String, to: String) -> Bool {
        renamex_np(from, to, UInt32(RENAME_EXCL)) == 0
    }
}
