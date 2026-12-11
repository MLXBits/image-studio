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
    /// when the pasteboard refuses them. With `removeSettings`, each item is a
    /// clean copy from ``OutgoingImages``; an image that can't be cleaned is skipped.
    @discardableResult
    static func copyImages(
        atPaths paths: [String], removeSettings: Bool,
        cacheRoot: URL = OutgoingImages.cacheRoot, to pasteboard: NSPasteboard = .general
    ) -> Int {
        let items = paths.compactMap { path in
            OutgoingImages.file(for: path, removeSettings: removeSettings, cacheRoot: cacheRoot)
                .flatMap { item(forPath: $0.path) }
        }
        guard !items.isEmpty else { return 0 }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items) ? items.count : 0
    }

    /// The image on `pasteboard` as a path: an image file's own path (extension in
    /// `extensions`), else raw image data saved to a temp PNG named with `tempPrefix`.
    /// `nil` when it holds no image. Throws when the temp PNG can't be written, so
    /// the caller can say so rather than keep a path to a missing file.
    static func pastedImagePath(
        tempPrefix: String, extensions: Set<String>, from pasteboard: NSPasteboard = .general
    ) throws -> String? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: { extensions.contains($0.pathExtension.lowercased()) }) {
            return url.path
        }
        guard let tiff = NSImage(pasteboard: pasteboard)?.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(tempPrefix)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).png")
        try png.write(to: tmp)
        return tmp.path
    }

    /// The pasteboard type and bytes that carry the image at `url` as pixels: PNG and
    /// JPEG as the file's own bytes, other formats as TIFF. Nil when the file is
    /// not an image any app could read. Shared by ``copyImages(atPaths:removeSettings:cacheRoot:to:)``
    /// and the gallery drag.
    static func pixelRepresentation(of url: URL) -> (type: NSPasteboard.PasteboardType, data: Data)? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier) else { return nil }
        // The type comes from the file's header, not its extension, so a
        // mislabelled file is declared as what it is.
        if type.conforms(to: .png) || type.conforms(to: .jpeg) {
            // Every image-pasting app reads PNG and JPEG, so the file's own bytes
            // go on as-is, with no decode.
            return (NSPasteboard.PasteboardType(type.identifier), data)
        }
        // WebP and other formats many apps can't read: re-encode as TIFF, the
        // type `NSImage` itself writes to the pasteboard.
        if let tiff = NSImage(data: data)?.tiffRepresentation {
            return (.tiff, tiff)
        }
        return nil
    }

    private static func item(forPath path: String) -> NSPasteboardItem? {
        let url = URL(fileURLWithPath: path)
        guard let pixels = pixelRepresentation(of: url) else { return nil }
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setData(pixels.data, forType: pixels.type)
        return item
    }
}
