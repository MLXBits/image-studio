import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Copies library images to a pasteboard, one pasteboard item per image.
///
/// Each item carries the image's file URL and its pixels. File-aware apps (Finder,
/// Mail, Messages, chat apps) take every item as a file, so a multi-selection
/// pastes in full. Image editors (Preview, Photoshop) paste only one image from
/// the pasteboard whatever is on it; the pixels let them take the first instead
/// of nothing.
enum ImagePasteboard {
    /// The latest copy to each pasteboard, by name: an earlier one to the same
    /// pasteboard that finishes later doesn't write. Set before a copy's first
    /// suspension, so tests can see that a copy has started.
    private(set) static var latestCopy: [NSPasteboard.Name: Int] = [:]

    /// The alert for a chosen or dropped image that couldn't be turned into a PNG.
    static func addFailed(_ error: Error) -> AppAlert {
        AppAlert(
            title: String(localized: "Couldn't Add the Image", comment: "Alert title"),
            message: AppAlert.sentences(AppAlert.reason(error))
        )
    }

    /// The alert for a chosen file that turned out not to be an image ImageIO can read.
    static func unreadable() -> AppAlert {
        AppAlert(
            title: String(localized: "Couldn't Add the Image", comment: "Alert title"),
            message: String(localized: "The file isn't an image this app can read.", comment: "Chosen image could not be decoded")
        )
    }

    /// The alert for a drop that held no image a well can use (HIG-W6-10).
    static func dropFailed() -> AppAlert {
        AppAlert(
            title: String(localized: "Couldn't Add the Image", comment: "Alert title"),
            message: String(localized: "Drop a PNG, JPEG, WebP, HEIC, TIFF or GIF image.", comment: "Drop failed: the next step")
        )
    }

    /// The alert for a pasted image that couldn't be saved to a file.
    static func pasteFailed(_ error: Error) -> AppAlert {
        AppAlert(
            title: String(localized: "Couldn't Paste the Image", comment: "Alert title"),
            message: AppAlert.sentences(
                AppAlert.reason(error),
                String(
                    localized: "Save the image to a file, then drag it here or click Choose.",
                    comment: "Paste failed: the next step"
                )
            )
        )
    }

    /// Replaces the pasteboard's contents with the images at `paths`, in order.
    /// Paths that cannot be read as images are skipped; when none can be, the
    /// pasteboard is left as it was. Returns the number of images written, or 0
    /// when the pasteboard refuses them (it has been cleared by then). With `removeSettings`, each item is a
    /// clean copy from ``OutgoingImages``; an image that can't be cleaned is skipped.
    ///
    /// With `removeSettings`, the files are cleaned and read off the main actor,
    /// so a large selection doesn't stall the app; the pasteboard is written on
    /// it. Without, they are read and written at once, as before cleaning
    /// existed, so a paste straight after Copy gets these images. Nil when a later
    /// copy to the same pasteboard started meanwhile (that one's images go on it instead),
    /// or anything else wrote to the pasteboard meanwhile (Copy Prompt, text
    /// copied in another app), which the images would otherwise overwrite.
    @discardableResult
    static func copyImages(
        atPaths paths: [String], removeSettings: Bool,
        cacheRoot: URL = OutgoingImages.cacheRoot, to pasteboard: NSPasteboard = .general
    ) async -> Int? {
        latestCopy[pasteboard.name, default: 0] += 1
        let ticket = latestCopy[pasteboard.name]
        let changeCount = pasteboard.changeCount
        let prepare: @Sendable () -> [CopiedImage] = {
            paths.compactMap { path in
                OutgoingImages.file(for: path, removeSettings: removeSettings, cacheRoot: cacheRoot)
                    .flatMap { url in pixelRepresentation(of: url).map { CopiedImage(url: url, type: $0.type, data: $0.data) } }
            }
        }
        let images = removeSettings ? await Task.detached(priority: .userInitiated, operation: prepare).value : prepare()
        guard ticket == latestCopy[pasteboard.name], pasteboard.changeCount == changeCount else { return nil }
        guard !images.isEmpty else { return 0 }
        let items = images.map { image in
            let item = NSPasteboardItem()
            item.setString(image.url.absoluteString, forType: .fileURL)
            item.setData(image.data, forType: image.type)
            if removeSettings {
                item.setString("", forType: OutgoingImages.clipboardCopyType)
            }
            return item
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items) ? items.count : 0
    }

    /// The image on `pasteboard` as a path: an image file's own path (a
    /// ``SourceImageFormat`` image still on disk; a HEIC, TIFF or GIF is copied to a
    /// temp PNG first), else raw image data saved to a temp PNG named with `tempPrefix`. A clean copy from ``OutgoingImages`` counts as
    /// raw data: the launch purge removes it once the clipboard moves on, and a
    /// source image must outlive that.
    /// `nil` when it holds no image. Throws when the temp PNG can't be written, so
    /// the caller can say so rather than keep a path to a missing file.
    static func pastedImagePath(
        tempPrefix: String, from pasteboard: NSPasteboard = .general,
        cacheRoot: URL = OutgoingImages.cacheRoot
    ) throws -> String? {
        let cache = cacheRoot.standardizedFileURL.path + "/"
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: { url in
               SourceImageFormat.isAcceptable(url) && FileManager.default.fileExists(atPath: url.path)
                   && !url.standardizedFileURL.path.hasPrefix(cache)
           }) {
            return try SourceImageFormat.usablePath(for: url.path, tempPrefix: tempPrefix)
        }
        guard let tiff = NSImage(pasteboard: pasteboard)?.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(tempPrefix)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).png")
        try png.write(to: tmp)
        return tmp.path
    }

    /// The pasteboard type ``pixelRepresentation(of:)`` would use for the image at
    /// `url`, read from the file's header alone. Nil when it is not an image.
    nonisolated static func pixelType(of url: URL) -> NSPasteboard.PasteboardType? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier) else { return nil }
        // The type comes from the file's header, not its extension, so a
        // mislabelled file is declared as what it is.
        return pixelType(for: type)
    }

    /// The pasteboard type an image file of `type` goes on as: PNG and JPEG as
    /// themselves; WebP and other formats many apps can't read as TIFF, the
    /// type `NSImage` itself writes to the pasteboard.
    nonisolated static func pixelType(for type: UTType) -> NSPasteboard.PasteboardType {
        type.conforms(to: .png) || type.conforms(to: .jpeg) ? NSPasteboard.PasteboardType(type.identifier) : .tiff
    }

    /// The pasteboard type and bytes that carry the image at `url` as pixels: PNG and
    /// JPEG as the file's own bytes, other formats as TIFF. Nil when the file is
    /// not an image any app could read. Shared by the clipboard copy and the gallery drag.
    nonisolated static func pixelRepresentation(of url: URL) -> (type: NSPasteboard.PasteboardType, data: Data)? {
        guard let type = pixelType(of: url),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        if type == .tiff {
            return NSImage(data: data)?.tiffRepresentation.map { (.tiff, $0) }
        }
        // Every image-pasting app reads PNG and JPEG, so the file's own bytes
        // go on as-is, with no decode.
        return (type, data)
    }
}

/// One image read for the pasteboard: the file handed over and its pixels.
nonisolated private struct CopiedImage: Sendable {
    let url: URL
    let type: NSPasteboard.PasteboardType
    let data: Data
}
