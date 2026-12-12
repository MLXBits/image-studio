import AppKit
import CoreTransferable
import ImageIO
import os
import UniformTypeIdentifiers

/// What an image handed to another app is: the original as it is, or a clean copy.
///
/// Copy, Share and drag-out all ask here, so they agree. With the setting off the
/// recipient gets the original file. With it on, the recipient gets a copy in the
/// cache with the prompt and settings removed, and the original stays as it is.
/// Copies are removed at the next launch (``purge(cacheRoot:before:)``); until then the
/// receiving app may still be reading them.
nonisolated enum OutgoingImages {
    private static let logger = Logger(subsystem: "com.mlxbits.image-studio", category: "OutgoingImages")

    /// The pasteboard type that carries the original inside this app, so a drop
    /// back onto the app can use the original and not the copy. Any app can
    /// read a drag's types, so it carries a ``dragToken(for:)``, never the path.
    static let privatePathType = NSPasteboard.PasteboardType("com.mlxbits.image-studio.image-path")

    /// Marks a clipboard item whose file is a copy in the cache, so the launch
    /// purge can tell from the clipboard's types alone (reading its contents
    /// could ask the user's permission) that it must look for a copy to keep.
    static let clipboardCopyType = NSPasteboard.PasteboardType("com.mlxbits.image-studio.outgoing-copy")

    /// ``privatePathType`` as a `UTType`, exported in Info.plist.
    static let privateUTType = UTType(exportedAs: "com.mlxbits.image-studio.image-path")

    /// The tokens this run has put on drags, and the paths they stand for.
    private static let dragTokens = OSAllocatedUnfairLock(initialState: DragTokenTable(capacity: DragTokenTable.defaultCapacity))

    static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.mlxbits.image-studio", isDirectory: true)
            .appendingPathComponent("Outgoing", isDirectory: true)
    }

    /// The file to hand over for the image at `path`: the original when
    /// `removeSettings` is false; otherwise a clean copy at
    /// `<cacheRoot>/<uuid>/<original name>`. Nil when no clean copy could be made.
    ///
    /// Only a PNG or JPEG is cleaned in place. Any other format (HEIC, TIFF,
    /// whose metadata ImageIO can't always remove; WebP, which it can't write)
    /// becomes a fresh PNG of the same pixels, named `<original base name>.png`.
    /// So the type is known before the copy is made
    /// (``deliveredType(for:removeSettings:)``), and a PNG or JPEG whose clean
    /// fails gives nil rather than a file of another type.
    static func file(for path: String, removeSettings: Bool, cacheRoot: URL = cacheRoot) -> URL? {
        file(for: path, removeSettings: removeSettings, cacheRoot: cacheRoot, cleanCopy: ImageMetadataWriter.cleanCopy)
    }

    /// ``file(for:removeSettings:cacheRoot:)`` with the cleaner passed in, so a
    /// test can make a clean fail.
    static func file(
        for path: String, removeSettings: Bool, cacheRoot: URL,
        cleanCopy: (String, URL) -> Bool
    ) -> URL? {
        guard removeSettings else { return URL(fileURLWithPath: path) }
        let original = URL(fileURLWithPath: path)
        let folder = cacheRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            logger.warning("Could not make a folder for an outgoing image: \(error.localizedDescription)")
            return nil
        }
        let copy = folder.appendingPathComponent(original.lastPathComponent)
        // A format that isn't cleaned in place goes straight to the fresh PNG.
        let type = sourceType(of: path)
        if type.map({ cleansInPlace($0) }) ?? true, cleanCopy(path, copy) {
            return copy
        }
        try? FileManager.default.removeItem(at: copy)
        // A PNG or JPEG whose clean failed stays failed: it was declared as its
        // own type. The bytes decide, not the name.
        guard let type, !cleansInPlace(type), let png = freshPNG(of: original, in: folder) else {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        return png
    }

    /// Removes the copies made before `cutoff`: called at launch with the
    /// launch time, in the background, so a copy handed over since (which
    /// another app may be reading) stays. An entry whose creation date can't be
    /// read stays too, and so does one holding a file in `keeping`: the
    /// clipboard outlives a quit, and a paste would find its file gone.
    static func purge(cacheRoot: URL = cacheRoot, before cutoff: Date, keeping: [URL] = []) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: cacheRoot, includingPropertiesForKeys: [.creationDateKey])
        else { return }
        let kept = keeping.map(\.standardizedFileURL.path)
        for entry in entries {
            guard let created = try? entry.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created < cutoff else { continue }
            let folder = entry.standardizedFileURL.path + "/"
            guard !kept.contains(where: { $0.hasPrefix(folder) }) else { continue }
            do {
                try fm.removeItem(at: entry)
            } catch {
                logger.warning("Could not remove an outgoing copy: \(error.localizedDescription)")
            }
        }
    }

    /// An opaque token for `path`, for ``privatePathType``: a drag's types can be
    /// read by any app, and a path carries the user name.
    static func dragToken(for path: String) -> String {
        dragTokens.withLock { $0.token(for: path) }
    }

    /// The path a ``dragToken(for:)`` stands for. Nil for a token this run
    /// never issued, or one old enough to be forgotten.
    static func dragPath(forToken token: String) -> String? {
        dragTokens.withLock { $0.path(for: token) }
    }

    /// The type of the file ``file(for:removeSettings:cacheRoot:)`` hands over,
    /// from the original's header: with `removeSettings`, a PNG or JPEG keeps its
    /// type and anything else is the fresh PNG. Nil when the file is not an image.
    static func deliveredType(for path: String, removeSettings: Bool) -> UTType? {
        guard let type = sourceType(of: path) else { return nil }
        return removeSettings && !cleansInPlace(type) ? .png : type
    }

    /// The image's type from its header, whatever its name says. Nil when the
    /// file is not an image.
    private static func sourceType(of path: String) -> UTType? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source) as String? else { return nil }
        return UTType(identifier)
    }

    /// Whether a clean copy of an image of `type` keeps that type: ImageIO
    /// removes every block from a PNG or JPEG, but not always from a HEIC or
    /// TIFF, and can't write a WebP.
    private static func cleansInPlace(_ type: UTType) -> Bool {
        type.conforms(to: .png) || type.conforms(to: .jpeg)
    }

    /// An item provider for dragging or sharing the image at `path`. The file is
    /// made when the receiver asks for it, so a drag that goes nowhere makes no
    /// copy. It is declared as the type it will be (``deliveredType(for:removeSettings:)``).
    static func itemProvider(for path: String, removeSettings: Bool, cacheRoot: URL = cacheRoot) -> NSItemProvider {
        let provider = NSItemProvider()
        let token = dragToken(for: path)
        provider.registerDataRepresentation(
            forTypeIdentifier: privateUTType.identifier, visibility: .ownProcess
        ) { completion in
            completion(Data(token.utf8), nil)
            return nil
        }
        let type = deliveredType(for: path, removeSettings: removeSettings)
            ?? UTType(filenameExtension: URL(fileURLWithPath: path).pathExtension) ?? .image
        provider.registerFileRepresentation(
            forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all
        ) { completion in
            if let url = file(for: path, removeSettings: removeSettings, cacheRoot: cacheRoot) {
                completion(url, false, nil)
            } else {
                completion(nil, false, CocoaError(.fileReadUnknown))
            }
            return nil
        }
        return provider
    }

    /// The pixels of `original` as a PNG in `folder`, with its orientation and
    /// provenance and nothing else. Provenance comes from the original's
    /// sidecar, or without one from the original's own tags.
    private static func freshPNG(of original: URL, in folder: URL) -> URL? {
        let destination = folder.appendingPathComponent(
            original.deletingPathExtension().lastPathComponent + ".png"
        )
        guard let source = CGImageSourceCreateWithURL(original as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let target = CGImageDestinationCreateWithURL(
                  destination as CFURL, UTType.png.identifier as CFString, 1, nil
              ) else { return nil }
        // The decoded pixels are unrotated: keep the source's orientation.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation].map { [kCGImagePropertyOrientation: $0] }
        CGImageDestinationAddImage(target, image, orientation as CFDictionary?)
        guard CGImageDestinationFinalize(target) else { return nil }
        let tagged = if FileManager.default.fileExists(atPath: MetadataSidecar.sidecarURL(for: original.path).path) {
            ImageMetadataWriter.embedFromSidecar(at: destination.path, sidecarOf: original.path, includeSettings: false)
        } else {
            ImageMetadataWriter.carryProvenance(from: original.path, to: destination.path)
        }
        guard tagged else {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        return destination
    }
}

/// Drag tokens and the paths they stand for, oldest first. Bounded: a token
/// older than the newest `capacity` is forgotten, and a drop of it falls back
/// to the drag's file URL.
nonisolated struct DragTokenTable {
    /// Enough for the largest multi-image drag a gallery makes in practice.
    static let defaultCapacity = 4096

    let capacity: Int
    private var paths: [String: String] = [:]
    private var order: [String] = []

    init(capacity: Int) {
        self.capacity = capacity
    }

    mutating func token(for path: String) -> String {
        let token = UUID().uuidString
        paths[token] = path
        order.append(token)
        if order.count > capacity {
            paths[order.removeFirst()] = nil
        }
        return token
    }

    func path(for token: String) -> String? {
        paths[token]
    }
}

/// An image to share or drag out, resolved by ``OutgoingImages`` when sent.
nonisolated struct OutgoingImage: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .image) { image in
            guard let url = OutgoingImages.file(for: image.path, removeSettings: image.removeSettings) else {
                throw CocoaError(.fileReadUnknown)
            }
            return SentTransferredFile(url)
        }
    }

    let path: String
    let removeSettings: Bool

    /// The file name the share sheet shows.
    var previewName: String {
        URL(fileURLWithPath: path).lastPathComponent
    }
}
