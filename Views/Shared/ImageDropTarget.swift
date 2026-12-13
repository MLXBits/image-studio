import SwiftUI
import UniformTypeIdentifiers

/// One drop target that accepts an image from any source the app can be handed one.
///
/// Representations, in the order they are tried:
/// - the app's own drag, a token for the original (``OutgoingImages/privatePathType``),
/// - a gallery or Finder drag, as `public.file-url` (``GalleryDragPayload``),
/// - image data or a promised file (a browser, Photos), saved to a temp file, and
/// - a path, or a `file://` URL, as plain text.
///
/// The well highlights only while ``DropAcceptance`` says the drag holds something it
/// can take (HIG-W6-10). A HEIC, TIFF or GIF becomes a PNG on the way in
/// (``SourceImageFormat``). Stacking two drop targets on one view means only one ever
/// receives the drag, so every representation is handled by this single target.
extension View {
    /// - Parameters:
    ///   - isTargeted: bound to the hover state so the well can highlight itself.
    ///   - allowsMultiple: when false only the first usable image is delivered.
    ///   - acceptsNew: false when the well is full: only the app's own drags (a
    ///     reorder) are taken then.
    ///   - onPaths: receives the usable paths on the main actor, never empty.
    ///   - onFailure: called when the drop held nothing usable.
    func imageDropTarget(
        isTargeted: Binding<Bool>,
        allowsMultiple: Bool = false,
        acceptsNew: Bool = true,
        onPaths: @escaping ([String]) -> Void,
        onFailure: @escaping () -> Void
    ) -> some View {
        onDrop(of: ImageDropResolver.types, delegate: ImageDropDelegate(
            isTargeted: isTargeted, allowsMultiple: allowsMultiple, acceptsNew: acceptsNew,
            onPaths: onPaths, onFailure: onFailure
        ))
    }
}

private struct ImageDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let allowsMultiple: Bool
    let acceptsNew: Bool
    let onPaths: ([String]) -> Void
    let onFailure: () -> Void

    private var acceptable: Bool {
        DropAcceptance.accepts(NSPasteboard(name: .drag), acceptsNew: acceptsNew)
    }

    func validateDrop(info _: DropInfo) -> Bool {
        acceptable
    }

    func dropEntered(info _: DropInfo) {
        isTargeted = acceptable
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: acceptable ? .copy : .forbidden)
    }

    func dropExited(info _: DropInfo) {
        isTargeted = false
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        let providers = info.itemProviders(for: ImageDropResolver.types)
        guard !providers.isEmpty else { return false }
        let allowsMultiple = allowsMultiple, onPaths = onPaths, onFailure = onFailure
        ImageDropResolver.resolve(providers: providers) { paths in
            if paths.isEmpty {
                onFailure()
            } else {
                onPaths(allowsMultiple ? paths : [paths[0]])
            }
        }
        return true
    }
}

/// Turns dropped item providers into paths mflux can read, whichever representation they carry.
enum ImageDropResolver {
    static let types: [UTType] = [OutgoingImages.privateUTType, .fileURL, .image, .text]

    /// Delivers the usable paths on the main actor, in drop order (it decides
    /// multi-image reference order). A provider is not Sendable, so each is read
    /// here, one after another; only its data crosses from the loading queue.
    static func resolve(providers: [NSItemProvider], completion: @escaping ([String]) -> Void) {
        Task {
            var paths: [String] = []
            for provider in providers {
                if let path = await path(from: provider),
                   let usable = await Task.detached(operation: { usable(path) }).value {
                    paths.append(usable)
                }
            }
            completion(paths)
        }
    }

    /// The path itself, or a PNG copy of it; nil when it is not an image on disk.
    nonisolated private static func usable(_ path: String) -> String? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return try? SourceImageFormat.usablePath(for: path, tempPrefix: "dropped")
    }

    private static func path(from provider: NSItemProvider) async -> String? {
        // The app's own drags carry a token for the original here, whatever file
        // URL they offer other apps (a clean copy, with settings removed). A token
        // that resolves to nothing (not this run's) falls back to the file URL.
        let privateType = OutgoingImages.privateUTType.identifier
        if provider.hasItemConformingToTypeIdentifier(privateType),
           let token = await data(of: provider, type: privateType).flatMap({ String(data: $0, encoding: .utf8) }),
           let original = OutgoingImages.dragPath(forToken: token) {
            return original
        }
        let fileURL = UTType.fileURL.identifier
        if provider.hasItemConformingToTypeIdentifier(fileURL) {
            return await data(of: provider, type: fileURL)
                .flatMap { URL(dataRepresentation: $0, relativeTo: nil) }?.path
        }
        // Image data or a promised file (Safari, Photos): the system hands over a
        // file that is gone once the handler returns, so it is copied first.
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            return await imageFile(of: provider)
        }
        // Some sources hand over a plain path string; tolerate a file:// URL too, since
        // some write the text representation of a URL rather than a bare path.
        let text = UTType.utf8PlainText.identifier
        guard provider.hasItemConformingToTypeIdentifier(text),
              let raw = await data(of: provider, type: text).flatMap({ String(data: $0, encoding: .utf8) })
        else { return nil }
        return DropAcceptance.textPath(raw)?.path
    }

    private static func data(of provider: NSItemProvider, type: String) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func imageFile(of provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(for: .image) { url, _, _ in
                continuation.resume(returning: url.flatMap { keepCopy(of: $0) })
            }
        }
    }

    /// Copies a file the system is about to delete into the temp folder, keeping its extension.
    nonisolated private static func keepCopy(of url: URL) -> String? {
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("dropped-\(UUID().uuidString.prefix(8))")
            .appendingPathExtension(url.pathExtension)
        return (try? FileManager.default.copyItem(at: url, to: copy)) == nil ? nil : copy.path
    }
}
