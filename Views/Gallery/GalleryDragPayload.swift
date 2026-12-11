import AppKit

/// What a gallery drag carries. Inside the app, the original's path on
/// ``OutgoingImages/privatePathType``, so a drop onto a folder or a source-image
/// well always resolves to the library file. To other apps, the image as a file
/// URL and as pixels: Finder copies the file, apps that take images attach it. A
/// bare path string would arrive as text instead.
///
/// The pixels are supplied when a receiver asks, so a drag does not read the
/// whole image up front. With `removeSettings` the file URL is a clean copy,
/// made at the first ask. A receiver that reads `.fileURL` while hovering asks
/// too, so a drag that goes nowhere can still have made a copy.
enum GalleryDragPayload {
    static func item(
        for path: String, removeSettings: Bool, cacheRoot: URL = OutgoingImages.cacheRoot
    ) -> NSPasteboardItem {
        let item = ProviderHoldingItem()
        item.setString(path, forType: OutgoingImages.privatePathType)
        let url = URL(fileURLWithPath: path)
        var lazyTypes: [NSPasteboard.PasteboardType] = []
        if removeSettings {
            lazyTypes.append(.fileURL)
        } else {
            item.setString(url.absoluteString, forType: .fileURL)
        }
        if let pixelType = ImagePasteboard.pixelType(of: url) {
            lazyTypes.append(pixelType)
        }
        if !lazyTypes.isEmpty {
            let provider = DragDataProvider(path: path, removeSettings: removeSettings, cacheRoot: cacheRoot)
            item.setDataProvider(provider, forTypes: lazyTypes)
            item.provider = provider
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
    var provider: DragDataProvider?
}

/// Supplies a drag's data when the receiver asks: the clean `.fileURL` copy, and
/// the image's pixels. When no clean copy can be made it supplies nothing for
/// `.fileURL`, never the original. Runs on whichever thread AppKit asks from.
nonisolated private final class DragDataProvider: NSObject, NSPasteboardItemDataProvider {
    private let path: String
    private let removeSettings: Bool
    private let cacheRoot: URL

    init(path: String, removeSettings: Bool, cacheRoot: URL) {
        self.path = path
        self.removeSettings = removeSettings
        self.cacheRoot = cacheRoot
    }

    func pasteboard(_: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .fileURL {
            guard removeSettings,
                  let url = OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cacheRoot) else { return }
            item.setString(url.absoluteString, forType: .fileURL)
            return
        }
        // The pixels of the file handed over: a clean copy's, with settings removed.
        guard let file = OutgoingImages.file(for: path, removeSettings: removeSettings, cacheRoot: cacheRoot),
              let pixels = ImagePasteboard.pixelRepresentation(of: file), pixels.type == type else { return }
        item.setData(pixels.data, forType: type)
    }
}
