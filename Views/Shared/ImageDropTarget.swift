import SwiftUI
import UniformTypeIdentifiers

/// One drop target that accepts an image from either source the app can be handed one.
///
/// Three pasteboard types:
/// - the app's own drag, a token for the original (``OutgoingImages/privatePathType``),
/// - a gallery or Finder drag arrives as `public.file-url` (``GalleryDragPayload``), and
/// - other sources may hand over a path, or a `file://` URL, as plain text.
///
/// The wells used to declare those as two separate targets on the same view —
/// `.dropDestination(for: String.self)` for the first and `.onDrop(of: [.fileURL])`
/// for the second. Stacking two drop targets means only one of them ever receives
/// the drag session, so whichever lost was silently dead. This handles both
/// representations inside a single `.onDrop`.
extension View {
    /// - Parameters:
    ///   - extensions: lowercased file extensions to accept; anything else is ignored.
    ///   - isTargeted: bound to the hover state so the well can highlight itself.
    ///   - allowsMultiple: when false only the first accepted path is delivered.
    ///   - onPaths: receives the accepted paths on the main actor, never empty.
    func imageDropTarget(
        extensions: Set<String>,
        isTargeted: Binding<Bool>,
        allowsMultiple: Bool = false,
        onPaths: @escaping ([String]) -> Void
    ) -> some View {
        onDrop(of: [OutgoingImages.privateUTType, .fileURL, .text], isTargeted: isTargeted) { providers in
            let candidates = allowsMultiple ? providers : Array(providers.prefix(1))
            guard !candidates.isEmpty else { return false }
            ImageDropResolver.resolve(providers: candidates) { paths in
                let accepted = paths.filter { extensions.contains(($0 as NSString).pathExtension.lowercased()) }
                guard !accepted.isEmpty else { return }
                onPaths(allowsMultiple ? accepted : Array(accepted.prefix(1)))
            }
            return true
        }
    }
}

/// Turns dropped item providers into file paths, whichever representation they carry.
enum ImageDropResolver {
    /// Delivers the paths on the main actor, in drop order (it decides
    /// multi-image reference order). A provider is not Sendable, so each is read
    /// here, one after another; only its data crosses from the loading queue.
    static func resolve(providers: [NSItemProvider], completion: @escaping ([String]) -> Void) {
        Task {
            var paths: [String] = []
            for provider in providers {
                if let path = await path(from: provider) {
                    paths.append(path)
                }
            }
            completion(paths)
        }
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
        // Some sources hand over a plain path string; tolerate a file:// URL too, since
        // some write the text representation of a URL rather than a bare path.
        let text = UTType.utf8PlainText.identifier
        guard provider.hasItemConformingToTypeIdentifier(text),
              let raw = await data(of: provider, type: text).flatMap({ String(data: $0, encoding: .utf8) })
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("file://"), let url = URL(string: trimmed) {
            return url.path
        }
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func data(of provider: NSItemProvider, type: String) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
