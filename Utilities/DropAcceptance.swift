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

    /// True for the app's own drag (always: a full list still reorders), and, when
    /// `acceptsNew`, for an image file among the dragged files, image data, an image
    /// file promise, or a path or `file://` URL to an image as text.
    static func accepts(_ pasteboard: NSPasteboard, acceptsNew: Bool) -> Bool {
        let types = pasteboard.types ?? []
        if types.contains(OutgoingImages.privatePathType) {
            return true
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

    /// A dragged text's file URL: a bare absolute path, or a `file://` URL.
    nonisolated static func textPath(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("file://") {
            return URL(string: trimmed)
        }
        return trimmed.hasPrefix("/") ? URL(fileURLWithPath: trimmed) : nil
    }
}
