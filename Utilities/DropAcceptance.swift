import AppKit
import UniformTypeIdentifiers

/// Whether a drag holds something a source-image well can take, read from the
/// drag's pasteboard while the drag hovers (HIG-W6-10: "show no visual feedback
/// when it can't"). Only types and file names are read, never file contents: this
/// runs on every mouse move over the well.
enum DropAcceptance {
    /// Image data a source can hand over in place of a file (a browser, a screenshot).
    private static let imageDataTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init(UTType.jpeg.identifier), .init(UTType.heic.identifier),
    ]

    /// The type a file promise (a drag from Photos) names its file's content with.
    private static let promisedContentType = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")

    /// When `acceptsNew`: true for the app's own drag, an image file among the dragged
    /// files, image data, an image file promise, or a path or `file://` URL to an image
    /// as text. When the well is full: true only for the app's own drag of images the
    /// well already holds (`contains`), a reorder; a new image gets no highlight.
    static func accepts(
        _ pasteboard: NSPasteboard, acceptsNew: Bool, contains: (String) -> Bool = { _ in false }
    ) -> Bool {
        let types = pasteboard.types ?? []
        if types.contains(OutgoingImages.privatePathType) {
            if acceptsNew {
                return true
            }
            let paths = ownDragPaths(pasteboard)
            return !paths.isEmpty && paths.allSatisfy { contains($0) }
        }
        guard acceptsNew else { return false }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           urls.contains(where: { SourceImageFormat.isAcceptable($0) }) {
            return true
        }
        if types.contains(where: { imageDataTypes.contains($0) }) {
            return true
        }
        let items = pasteboard.pasteboardItems ?? []
        if items.contains(where: { item in
            item.string(forType: promisedContentType).flatMap { UTType($0) }?.conforms(to: .image) == true
        }) {
            return true
        }
        return items.contains { item in
            item.string(forType: .string).flatMap { textPath($0) }.map { SourceImageFormat.isAcceptable($0) } == true
        }
    }

    /// The originals an app's own drag stands for, in drag order, from the tokens on
    /// ``OutgoingImages/privatePathType``. Empty for any other drag, and when no token
    /// is this run's. An item whose token the bounded table has forgotten gives its
    /// file URL instead, as a drop read from the item providers would.
    static func ownDragPaths(_ pasteboard: NSPasteboard) -> [String] {
        let items = pasteboard.pasteboardItems ?? []
        let originals = items.map { item in
            item.string(forType: OutgoingImages.privatePathType).flatMap { OutgoingImages.dragPath(forToken: $0) }
        }
        guard originals.contains(where: { $0 != nil }) else { return [] }
        return zip(items, originals).compactMap { item, original in
            original ?? item.string(forType: .fileURL).flatMap { URL(string: $0) }?.path
        }
    }

    /// A dragged text's file URL: a bare absolute path, or a `file://` URL.
    nonisolated static func textPath(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("file://") {
            return URL(string: trimmed)
        }
        return trimmed.hasPrefix("/") ? URL(fileURLWithPath: trimmed) : nil
    }
}
