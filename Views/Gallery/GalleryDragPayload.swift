import AppKit

/// What a gallery drag carries. Inside the app, the original's path on
/// ``OutgoingImages/privatePathType``, so a drop onto a folder or a source-image
/// well always resolves to the library file. To other apps, the image as a file
/// URL: Finder copies the file, apps that take images attach it. A bare path
/// string would arrive as text instead.
///
/// With `removeSettings` the file URL is a clean copy, made only when the
/// receiver asks for it, so a drag that goes nowhere makes no copy.
enum GalleryDragPayload {
    static func item(for path: String, removeSettings: Bool) -> NSPasteboardItem {
        let item = ProviderHoldingItem()
        item.setString(path, forType: OutgoingImages.privatePathType)
        if removeSettings {
            let provider = CleanFileProvider(path: path)
            item.setDataProvider(provider, forTypes: [.fileURL])
            item.provider = provider
        } else {
            let url = URL(fileURLWithPath: path)
            item.setString(url.absoluteString, forType: .fileURL)
            if let pixels = ImagePasteboard.pixelRepresentation(of: url) {
                item.setData(pixels.data, forType: pixels.type)
            }
        }
        return item
    }

    /// The dragged image's path: the private path when there is one, else the
    /// file URL. Nil when the item carries neither.
    static func path(from item: NSPasteboardItem) -> String? {
        if let original = item.string(forType: OutgoingImages.privatePathType) {
            return original
        }
        guard let raw = item.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL else {
            return nil
        }
        return url.path
    }
}

/// An item that keeps its data provider alive: `NSPasteboardItem` holds one
/// weakly, and a provider released before the drop would supply nothing.
nonisolated private final class ProviderHoldingItem: NSPasteboardItem {
    var provider: CleanFileProvider?
}

/// Supplies a drag's `.fileURL` when the receiver asks: a clean copy of the image.
/// When no copy can be made it supplies nothing, never the original.
nonisolated private final class CleanFileProvider: NSObject, NSPasteboardItemDataProvider {
    private let path: String

    init(path: String) {
        self.path = path
    }

    func pasteboard(_: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .fileURL,
              let url = OutgoingImages.file(for: path, removeSettings: true) else { return }
        item.setString(url.absoluteString, forType: .fileURL)
    }
}
