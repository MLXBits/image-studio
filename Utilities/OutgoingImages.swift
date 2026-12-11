import AppKit
import CoreTransferable
import ImageIO
import OSLog
import UniformTypeIdentifiers

/// What an image handed to another app is: the original as it is, or a clean copy.
///
/// Copy, Share and drag-out all ask here, so they agree. With the setting off the
/// recipient gets the original file. With it on, the recipient gets a copy in the
/// cache with the prompt and settings removed, and the original stays as it is.
/// Copies are removed at the next launch (``purge(cacheRoot:)``); until then the
/// receiving app may still be reading them.
nonisolated enum OutgoingImages {
    private static let logger = Logger(subsystem: "com.mlxbits.image-studio", category: "OutgoingImages")

    /// The pasteboard type that carries the original's path inside this app, so a
    /// drop back onto the app can use the original and not the copy.
    static let privatePathType = NSPasteboard.PasteboardType("com.mlxbits.image-studio.image-path")

    /// ``privatePathType`` as a `UTType`, exported in Info.plist.
    static let privateUTType = UTType(exportedAs: "com.mlxbits.image-studio.image-path")

    static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.mlxbits.image-studio", isDirectory: true)
            .appendingPathComponent("Outgoing", isDirectory: true)
    }

    /// The file to hand over for the image at `path`: the original when
    /// `removeSettings` is false; otherwise a clean copy at
    /// `<cacheRoot>/<uuid>/<original name>`. Nil when no clean copy could be made.
    ///
    /// A copy that can't be cleaned in place (a HEIC or TIFF whose metadata
    /// ImageIO can't remove) becomes a fresh PNG of the same pixels, named
    /// `<original base name>.png`.
    static func file(for path: String, removeSettings: Bool, cacheRoot: URL = cacheRoot) -> URL? {
        file(for: path, removeSettings: removeSettings, cacheRoot: cacheRoot, cleanCopy: ImageMetadataWriter.cleanCopy)
    }

    /// ``file(for:removeSettings:cacheRoot:)`` with the cleaner passed in, so a
    /// test can force the PNG fallback.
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
        if cleanCopy(path, copy) {
            return copy
        }
        try? FileManager.default.removeItem(at: copy)
        guard original.pathExtension.lowercased() != "png", let png = freshPNG(of: original, in: folder) else {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        return png
    }

    /// Removes every copy. Called once at launch, when nothing is reading them.
    static func purge(cacheRoot: URL = cacheRoot) {
        guard FileManager.default.fileExists(atPath: cacheRoot.path) else { return }
        do {
            try FileManager.default.removeItem(at: cacheRoot)
        } catch {
            logger.warning("Could not empty the outgoing cache: \(error.localizedDescription)")
        }
    }

    /// An item provider for dragging or sharing the image at `path`. The file is
    /// made when the receiver asks for it, so a drag that goes nowhere makes no copy.
    static func itemProvider(for path: String, removeSettings: Bool) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(
            forTypeIdentifier: privateUTType.identifier, visibility: .ownProcess
        ) { completion in
            completion(Data(path.utf8), nil)
            return nil
        }
        let type = UTType(filenameExtension: URL(fileURLWithPath: path).pathExtension) ?? .image
        provider.registerFileRepresentation(
            forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all
        ) { completion in
            if let url = file(for: path, removeSettings: removeSettings) {
                completion(url, false, nil)
            } else {
                completion(nil, false, CocoaError(.fileReadUnknown))
            }
            return nil
        }
        return provider
    }

    /// The pixels of `original` as a PNG in `folder`, with provenance from the
    /// original's sidecar when it has one and nothing else.
    private static func freshPNG(of original: URL, in folder: URL) -> URL? {
        let destination = folder.appendingPathComponent(
            original.deletingPathExtension().lastPathComponent + ".png"
        )
        guard let source = CGImageSourceCreateWithURL(original as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let target = CGImageDestinationCreateWithURL(
                  destination as CFURL, UTType.png.identifier as CFString, 1, nil
              ) else { return nil }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { return nil }
        if FileManager.default.fileExists(atPath: MetadataSidecar.sidecarURL(for: original.path).path),
           !ImageMetadataWriter.embedFromSidecar(at: destination.path, sidecarOf: original.path, includeSettings: false) {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        return destination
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
