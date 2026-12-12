import Foundation
import ImageIO
import os

/// How an Export… went, for the alert that follows it.
nonisolated enum ExportOutcome: Equatable {
    /// Written, or cancelled: nothing to say.
    case done
    /// These files could not be written.
    case failed([URL])
    /// The chosen file is the image being exported, so it was left alone.
    case overSource(URL)
}

/// Writes one image to a chosen place in a chosen format, with or without the
/// prompt and settings. Fails closed: a file that may carry the prompt when the
/// box is clear is removed, never kept.
nonisolated enum ImageExporter {
    private static let logger = Logger(subsystem: "com.mlxbits.image-studio", category: "ImageExporter")
    private static let lossyQuality = 0.9

    /// True when `url` now holds the image. An existing `url` is never replaced;
    /// the caller picks a fresh name. On failure nothing is left at `url`. The
    /// file is built at `url` itself, so `url` is a staging file: the panel
    /// goes through ``exportNew(_:to:format:includeSettings:)`` or
    /// ``exportReplacing(_:to:format:includeSettings:onStaged:)``.
    static func export(_ path: String, to url: URL, format: ExportFormat, includeSettings: Bool) -> Bool {
        guard !FileManager.default.fileExists(atPath: url.path) else {
            logger.warning("Did not export over an existing file")
            return false
        }
        // A copy keeps the source's bytes, so only a PNG is copied to a PNG.
        let done = if format == .png, isPNG(path) {
            exportPNG(path, to: url, includeSettings: includeSettings)
        } else {
            exportReencoded(path, to: url, format: format, includeSettings: includeSettings)
        }
        if !done {
            try? FileManager.default.removeItem(at: url)
        }
        return done
    }

    private static func exportPNG(_ path: String, to url: URL, includeSettings: Bool) -> Bool {
        guard includeSettings else {
            return ImageMetadataWriter.cleanCopy(of: path, to: url)
        }
        guard ImageMetadataWriter.unlockedCopy(of: path, to: url) else { return false }
        // The copy is for other apps: no cull flag, rating or Finder tags.
        guard ImageMetadataWriter.removePrivateAttributes(at: url.path) else { return false }
        // An image with no sidecar has no block of ours to write: a plain copy.
        guard FileManager.default.fileExists(atPath: MetadataSidecar.sidecarURL(for: path).path) else { return true }
        return ImageMetadataWriter.embedFromSidecar(at: url.path, sidecarOf: path, includeSettings: true)
    }

    /// Whether the file's header is a PNG's, whatever its name says.
    private static func isPNG(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 8)).map { PNGChunks.isPNG($0) } ?? false
    }

    private static func exportReencoded(
        _ path: String, to url: URL, format: ExportFormat, includeSettings: Bool
    ) -> Bool {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithURL(
                  url as CFURL, format.utType.identifier as CFString, 1, nil
              ) else {
            logger.warning("Could not read an image to export")
            return false
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: lossyQuality]
        // The decoded pixels are unrotated: keep the source's orientation.
        if let orientation = props?[kCGImagePropertyOrientation] {
            options[kCGImagePropertyOrientation] = orientation
        }
        // JPEG has no alpha: transparent pixels become white, not black.
        let flattened = format == .jpeg ? (onWhite(image) ?? image) : image
        CGImageDestinationAddImage(destination, flattened, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return false }
        // The re-encode carries no source metadata; now the block, or provenance only.
        // The writer's `clean` reads the sidecar beside the file it cleans, so a copy
        // uses the sidecar-aware embed with settings off.
        if FileManager.default.fileExists(atPath: MetadataSidecar.sidecarURL(for: path).path) {
            return ImageMetadataWriter.embedFromSidecar(at: url.path, sidecarOf: path, includeSettings: includeSettings)
        }
        // No sidecar, so no block of ours: the original's own provenance, if it has any,
        // and when ticked its UserComment, which a plain PNG copy would keep too.
        return ImageMetadataWriter.carryProvenance(from: path, to: url.path, includeSettings: includeSettings)
    }

    /// `image` drawn over white, or nil when it has no alpha or can't be drawn.
    private static func onWhite(_ image: CGImage) -> CGImage? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return nil
        default: break
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// True when `url` is one of the `sources`: an export must never be written
    /// over an image it is exporting. Compared as resolved paths, and, when `url`
    /// exists, as files: on a case-insensitive volume `fox.png` is `Fox.png`.
    static func isSource(_ url: URL, among sources: [String]) -> Bool {
        let target = url.resolvingSymlinksInPath().standardizedFileURL
        let targetID = fileIdentity(target)
        return sources.contains { source in
            let resolved = URL(fileURLWithPath: source).resolvingSymlinksInPath().standardizedFileURL
            if resolved.path == target.path {
                return true
            }
            return targetID.map { $0 == fileIdentity(resolved) } ?? false
        }
    }

    /// The volume and file number of the file at `url`, or nil when there is none.
    private static func fileIdentity(_ url: URL) -> String? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }

    /// As ``export(_:to:format:includeSettings:)``, but `url` may exist (the
    /// save panel asked about replacing it). The export is built and rewritten
    /// in a staging folder on `url`'s volume, then moved onto `url`, or swapped
    /// in over it: a save panel grants the chosen file only, not the hidden
    /// siblings a rewrite beside it would need. A failure leaves an old file as
    /// it was. `onStaged` sees the finished file before it moves; tests use it.
    static func exportReplacing(
        _ path: String, to url: URL, format: ExportFormat, includeSettings: Bool, onStaged: (URL) -> Void = { _ in }
    ) -> Bool {
        staged(path, for: url, format: format, includeSettings: includeSettings) { staged in
            onStaged(staged)
            let fm = FileManager.default
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: staged)
            } else {
                try fm.moveItem(at: staged, to: url)
            }
        }
    }

    /// As ``export(_:to:format:includeSettings:)``, for a name picked inside a
    /// chosen folder: built in a staging folder, then moved in only while `url`
    /// is still free. A file something else made at `url` meanwhile is neither
    /// replaced nor removed.
    static func exportNew(_ path: String, to url: URL, format: ExportFormat, includeSettings: Bool) -> Bool {
        staged(path, for: url, format: format, includeSettings: includeSettings) { staged in
            guard renamex_np(staged.path, url.path, UInt32(RENAME_EXCL)) != 0 else { return }
            // A volume that can't (FAT, most SMB shares), or staging on another volume:
            // a copy into a file created only if the name is still free.
            guard errno == ENOTSUP || errno == EINVAL || errno == EXDEV else { throw posixError() }
            try copyExclusively(staged, to: url)
        }
    }

    /// Copies `source` into a new file at `url`. The create is the check
    /// (`O_EXCL`), so a file made at `url` meanwhile is refused, not replaced;
    /// a copy that fails part way removes only the file it created.
    private static func copyExclusively(_ source: URL, to url: URL) throws {
        let input = open(source.path, O_RDONLY | O_CLOEXEC)
        guard input >= 0 else { throw posixError() }
        defer { close(input) }
        let output = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard output >= 0 else { throw posixError() }
        defer { close(output) }
        guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_ALL)) == 0 else {
            let error = posixError()
            removeCreated(output, at: url)
            throw error
        }
    }

    /// Removes the file `fd` was created as, which a failed copy left part
    /// written. There is no unlink by descriptor, so the name is removed only
    /// while it is still that file (volume, file number and birth time); a file
    /// put at `url` since is left alone, and so is the partial one, emptied.
    private static func removeCreated(_ fd: Int32, at url: URL) {
        ftruncate(fd, 0)
        var created = stat()
        var current = stat()
        guard fstat(fd, &created) == 0, lstat(url.path, &current) == 0,
              created.st_dev == current.st_dev, created.st_ino == current.st_ino,
              created.st_birthtimespec.tv_sec == current.st_birthtimespec.tv_sec,
              created.st_birthtimespec.tv_nsec == current.st_birthtimespec.tv_nsec else {
            logger.warning("Left a failed export's file in place: another file may have taken its name")
            return
        }
        unlink(url.path)
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    /// Builds the export in a staging folder on `url`'s volume, then hands the
    /// finished file to `place`. The staging folder goes either way.
    private static func staged(
        _ path: String, for url: URL, format: ExportFormat, includeSettings: Bool, place: (URL) throws -> Void
    ) -> Bool {
        let fm = FileManager.default
        let staging: URL
        do {
            staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        } catch {
            logger.warning("Could not make a folder to build an export in: \(error.localizedDescription)")
            return false
        }
        defer { try? fm.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(url.lastPathComponent)
        guard export(path, to: staged, format: format, includeSettings: includeSettings) else { return false }
        do {
            try place(staged)
            return true
        } catch {
            logger.warning("Could not put an export in place: \(error.localizedDescription)")
            return false
        }
    }
}
