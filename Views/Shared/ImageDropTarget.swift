import os
import SwiftUI
import UniformTypeIdentifiers

/// One drop target that accepts an image from either source the app can be handed one.
///
/// Three pasteboard types:
/// - the app's own drag, the original's path (``OutgoingImages/privatePathType``),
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
    static func resolve(providers: [NSItemProvider], completion: @escaping ([String]) -> Void) {
        let group = DispatchGroup()
        // Indexed so the delivered order matches the drop order regardless of which
        // provider finishes loading first — it decides multi-image reference order.
        // Providers call back on background queues, so the map lives behind a lock.
        let byIndex = OSAllocatedUnfairLock(initialState: [Int: String]())

        for (index, provider) in providers.enumerated() {
            group.enter()
            path(from: provider) { path in
                if let path {
                    byIndex.withLock { $0[index] = path }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            completion(byIndex.withLock { map in map.keys.sorted().compactMap { map[$0] } })
        }
    }

    private static func path(from provider: NSItemProvider, completion: @escaping @Sendable (String?) -> Void) {
        // The app's own drags carry the original's path here, whatever file URL
        // they offer other apps (a clean copy, with settings removed).
        let privateType = OutgoingImages.privateUTType.identifier
        if provider.hasItemConformingToTypeIdentifier(privateType) {
            provider.loadDataRepresentation(forTypeIdentifier: privateType) { data, _ in
                completion(data.flatMap { String(data: $0, encoding: .utf8) })
            }
            return
        }
        let fileURL = UTType.fileURL.identifier
        if provider.hasItemConformingToTypeIdentifier(fileURL) {
            provider.loadDataRepresentation(forTypeIdentifier: fileURL) { data, _ in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else {
                    completion(nil); return
                }
                completion(url.path)
            }
            return
        }
        // Some sources hand over a plain path string; tolerate a file:// URL too, since
        // some write the text representation of a URL rather than a bare path.
        let text = UTType.utf8PlainText.identifier
        if provider.hasItemConformingToTypeIdentifier(text) {
            provider.loadDataRepresentation(forTypeIdentifier: text) { data, _ in
                guard let data, let raw = String(data: data, encoding: .utf8) else {
                    completion(nil); return
                }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("file://"), let url = URL(string: trimmed) {
                    completion(url.path)
                } else {
                    completion(trimmed.isEmpty ? nil : trimmed)
                }
            }
            return
        }
        completion(nil)
    }
}
