import AppKit
import os

/// What a gallery drag carries. Inside the app, a token for the original on
/// ``OutgoingImages/privatePathType`` (any app can read a drag's types, so never
/// the path), so a drop onto a folder or a source-image well always resolves to
/// the library file. To other apps, the image as a file
/// URL and as pixels: Finder copies the file, apps that take images attach it. A
/// bare path string would arrive as text instead.
///
/// The pixels are supplied when a receiver asks, so a drag does not read the
/// whole image up front. With `removeSettings` the file URL is a clean copy,
/// made at the first ask and shared by both types. A receiver that reads
/// `.fileURL` while hovering asks too, so a drag that goes nowhere can still
/// have made a copy. The pixels are declared as the type the handed-over file
/// will have: a clean WebP is a PNG.
enum GalleryDragPayload {
    static func item(
        for path: String, removeSettings: Bool, cacheRoot: URL = OutgoingImages.cacheRoot
    ) -> NSPasteboardItem {
        let item = ProviderHoldingItem()
        item.setString(OutgoingImages.dragToken(for: path), forType: OutgoingImages.privatePathType)
        let url = URL(fileURLWithPath: path)
        var lazyTypes: [NSPasteboard.PasteboardType] = []
        if removeSettings {
            lazyTypes.append(.fileURL)
        } else {
            item.setString(url.absoluteString, forType: .fileURL)
        }
        if let delivered = OutgoingImages.deliveredType(for: path, removeSettings: removeSettings) {
            lazyTypes.append(ImagePasteboard.pixelType(for: delivered))
        }
        if !lazyTypes.isEmpty {
            let provider = DragDataProvider(path: path, removeSettings: removeSettings, cacheRoot: cacheRoot)
            item.setDataProvider(provider, forTypes: lazyTypes)
            item.provider = provider
        }
        return item
    }

    /// The dragged image's path: the original the private token stands for,
    /// else the file URL. Nil when the item carries neither.
    static func path(from item: NSPasteboardItem) -> String? {
        if let token = item.string(forType: OutgoingImages.privatePathType),
           let original = OutgoingImages.dragPath(forToken: token) {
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
/// The file is resolved once, at the first ask, so one drop makes one copy.
nonisolated private final class DragDataProvider: NSObject, NSPasteboardItemDataProvider {
    private let path: String
    private let removeSettings: Bool
    private let cacheRoot: URL
    /// The file handed over, once resolved: nil inside until the first ask.
    private let resolved = OSAllocatedUnfairLock<URL??>(initialState: nil)

    init(path: String, removeSettings: Bool, cacheRoot: URL) {
        self.path = path
        self.removeSettings = removeSettings
        self.cacheRoot = cacheRoot
    }

    func pasteboard(_: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .fileURL {
            guard removeSettings, let url = file() else { return }
            item.setString(url.absoluteString, forType: .fileURL)
            return
        }
        // The pixels of the file handed over: a clean copy's, with settings removed.
        guard let file = file(), let pixels = ImagePasteboard.pixelRepresentation(of: file) else { return }
        if pixels.type == type {
            item.setData(pixels.data, forType: type)
        } else if type == .tiff, let tiff = NSImage(data: pixels.data)?.tiffRepresentation {
            // A HEIC whose clean copy fell back to a PNG was declared as TIFF.
            item.setData(tiff, forType: .tiff)
        }
    }

    /// The file to hand over, made at the first ask and reused after: the
    /// lock is held while it is made, so a second ask waits for the first copy.
    private func file() -> URL? {
        let path = path
        let removeSettings = removeSettings
        let cacheRoot = cacheRoot
        return resolved.withLock { cached in
            if let cached {
                return cached
            }
            let url = OutgoingImages.file(for: path, removeSettings: removeSettings, cacheRoot: cacheRoot)
            cached = .some(url)
            return url
        }
    }
}
