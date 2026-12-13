import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing
import UniformTypeIdentifiers

@Suite("Gallery drag payload")
struct GalleryDragPayloadTests {
    private let root = FakeRuntime.tempDirectory("GalleryDragPayloadTests")

    private var cache: URL {
        root.appendingPathComponent("cache", isDirectory: true)
    }

    /// A real 4×4 PNG in the temp folder.
    private func image(_ name: String = "a.png") throws -> String {
        try TestImages.write(name, in: root)
    }

    @Test func carriesTheImageAsAFileURL() throws {
        let item = GalleryDragPayload.item(for: "/Users/me/Pictures/Board/a.png", removeSettings: false)
        let raw = try #require(item.string(forType: .fileURL))
        #expect(URL(string: raw)?.isFileURL == true)
        // No plain-text copy: apps that read text first would paste the path, not the image.
        #expect(item.string(forType: .string) == nil)
    }

    @Test func pathRoundTripsThroughSpacesAndUnicode() {
        let path = "/Users/me/My Images/Fête board/café 01.png"
        #expect(GalleryDragPayload.path(from: GalleryDragPayload.item(for: path, removeSettings: false)) == path)
    }

    @Test func anItemWithoutAFileURLHasNoPath() {
        let item = NSPasteboardItem()
        item.setString("/just/text.png", forType: .string)
        #expect(GalleryDragPayload.path(from: item) == nil)
    }

    /// Writes `item` to a private named pasteboard, returns what a receiver reads back.
    private func readBack(_ item: NSPasteboardItem, _ read: (NSPasteboardItem) throws -> Void) throws {
        let board = NSPasteboard(name: .init("test-\(UUID())"))
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.writeObjects([item]))
        let written = try #require(board.pasteboardItems?.first)
        try read(written)
        // The lazy provider must outlive the write.
        withExtendedLifetime(item) {}
    }

    @Test func dragCarriesThePrivatePathAndTheOriginalFile() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try image()
        let item = GalleryDragPayload.item(for: path, removeSettings: false, cacheRoot: cache)
        let token = try #require(item.string(forType: OutgoingImages.privatePathType))
        #expect(OutgoingImages.dragPath(forToken: token) == path)
        #expect(item.string(forType: .fileURL) == URL(fileURLWithPath: path).absoluteString)
        // The pixels are lazy: declared on the item, read when a receiver asks.
        let png = NSPasteboard.PasteboardType(UTType.png.identifier)
        #expect(item.types.contains(png))
        try readBack(item) { written in
            let original = try Data(contentsOf: URL(fileURLWithPath: path))
            #expect(written.data(forType: png) == original)
        }
    }

    /// A drag of a clean copy dropped on another folder finds the original, read back
    /// as the drop reads it, without making the copy.
    @Test func aCleanCopyDragDropsAsTheOriginal() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try image()
        for removeSettings in [true, false] {
            let item = GalleryDragPayload.item(for: path, removeSettings: removeSettings, cacheRoot: cache)
            try readBack(item) { written in
                #expect(GalleryDragPayload.path(from: written) == path)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: cache.path))
    }

    @Test func dragReadsThePrivatePathFirst() {
        let item = NSPasteboardItem()
        let cached = URL(fileURLWithPath: "/Users/me/Library/Caches/com.mlxbits.image-studio/Outgoing/x/a.png")
        item.setString(cached.absoluteString, forType: .fileURL)
        item.setString(OutgoingImages.dragToken(for: "/Users/me/original.png"), forType: OutgoingImages.privatePathType)
        #expect(GalleryDragPayload.path(from: item) == "/Users/me/original.png")

        // A token this run never issued (another app's, or an old one): the file URL.
        let stranger = NSPasteboardItem()
        stranger.setString(cached.absoluteString, forType: .fileURL)
        stranger.setString(UUID().uuidString, forType: OutgoingImages.privatePathType)
        #expect(GalleryDragPayload.path(from: stranger) == cached.path)
    }

    /// Any app can read a drag's types: the private one carries a token, never
    /// the path and its user name.
    @Test func thePrivateTypeNeverCarriesAPath() async throws {
        let path = try image("fox in snow.png")
        let item = GalleryDragPayload.item(for: path, removeSettings: false, cacheRoot: cache)
        let token = try #require(item.string(forType: OutgoingImages.privatePathType))
        #expect(!token.contains("/"))
        #expect(!token.contains("fox"))
        #expect(token != GalleryDragPayload.item(for: path, removeSettings: false, cacheRoot: cache)
            .string(forType: OutgoingImages.privatePathType))

        let provider = OutgoingImages.itemProvider(for: path, removeSettings: false)
        let data: Data? = await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: OutgoingImages.privateUTType.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
        let carried = try #require(data.flatMap { String(data: $0, encoding: .utf8) })
        #expect(!carried.contains("/"))
        #expect(OutgoingImages.dragPath(forToken: carried) == path)
    }

    @Test func theTokenTableKeepsOnlyTheNewestEntries() {
        var table = DragTokenTable(capacity: 2)
        let first = table.token(for: "/a.png")
        let second = table.token(for: "/b.png")
        let third = table.token(for: "/c.png")
        #expect(table.path(for: first) == nil)
        #expect(table.path(for: second) == "/b.png")
        #expect(table.path(for: third) == "/c.png")
    }

    @Test func removingSettingsDoesNotPutTheOriginalOnFileURLEagerly() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try image()
        let item = GalleryDragPayload.item(for: path, removeSettings: true, cacheRoot: cache)
        #expect(item.types.contains(.fileURL))
        try readBack(item) { written in
            let raw = try #require(written.string(forType: .fileURL))
            let resolved = try #require(URL(string: raw))
            #expect(resolved.path.hasPrefix(cache.path))
            #expect(resolved.path != path)
            // In the app the drop still resolves to the original.
            #expect(GalleryDragPayload.path(from: written) == path)
        }
    }

    @Test func aFailedCleanPutsNothingOnFileURL() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let notAnImage = root.appendingPathComponent("notes.png")
        try Data("not an image".utf8).write(to: notAnImage)
        let item = GalleryDragPayload.item(for: notAnImage.path, removeSettings: true, cacheRoot: cache)
        try readBack(item) { written in
            #expect(written.string(forType: .fileURL) == nil)
        }
    }

    @Test func pixelsWithSettingsRemovedComeFromTheCleanCopy() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try image()
        let marker = "PROMPT-MARKER-\(UUID().uuidString)"
        let block = EmbeddedMetadata(
            userComment: #"{"prompt":"\#(marker)"}"#, sourceType: .trainedAlgorithmicMedia, creatorTool: "T 1"
        )
        #expect(ImageMetadataWriter.embed(block, at: path))
        let original = try Data(contentsOf: URL(fileURLWithPath: path))
        #expect(original.range(of: Data(marker.utf8)) != nil)
        let png = NSPasteboard.PasteboardType(UTType.png.identifier)
        let item = GalleryDragPayload.item(for: path, removeSettings: true, cacheRoot: cache)
        try readBack(item) { written in
            let data = try #require(written.data(forType: png))
            #expect(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
            #expect(data.range(of: Data(marker.utf8)) == nil)
        }
    }

    @Test func aFailedCleanPutsNoPixelsOnThePasteboard() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try image()
        // A PNG header with the rest cut off still declares a pixel type, and cannot be cleaned.
        let whole = try Data(contentsOf: URL(fileURLWithPath: path))
        let broken = root.appendingPathComponent("broken.png")
        try whole.prefix(40).write(to: broken)
        let png = NSPasteboard.PasteboardType(UTType.png.identifier)
        let item = GalleryDragPayload.item(for: broken.path, removeSettings: true, cacheRoot: cache)
        #expect(item.types.contains(png))
        try readBack(item) { written in
            #expect(written.data(forType: png) == nil)
        }
    }

    @Test func aProviderWithThePrivateTypeResolvesToTheOriginal() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try image()
        let other = try TestImages.write("b.png", in: root)
        let provider = OutgoingImages.itemProvider(for: path, removeSettings: true, cacheRoot: cache)
        // A private type that resolves to nothing falls back to the file URL.
        let stranger = NSItemProvider()
        stranger.registerDataRepresentation(
            forTypeIdentifier: OutgoingImages.privateUTType.identifier, visibility: .all
        ) { completion in
            completion(Data(UUID().uuidString.utf8), nil)
            return nil
        }
        stranger.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            completion(URL(fileURLWithPath: other).dataRepresentation, nil)
            return nil
        }
        let resolved: [String] = await withCheckedContinuation { continuation in
            ImageDropResolver.resolve(providers: [provider, stranger]) { continuation.resume(returning: $0) }
        }
        #expect(resolved == [path, other])
    }

    /// A 1×1 lossy WebP: a clean copy of one is always the fallback PNG.
    private func webp() throws -> String {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("w.webp")
        try #require(Data(base64Encoded: "UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoBAAEAAwA0JaQAA3AA/vuUAAA="))
            .write(to: url)
        return url.path
    }

    @Test func aCleanWebPDragDeclaresThePNGItDelivers() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try webp()
        let png = NSPasteboard.PasteboardType(UTType.png.identifier)
        let item = GalleryDragPayload.item(for: path, removeSettings: true, cacheRoot: cache)
        #expect(item.types.contains(png))
        #expect(!item.types.contains(.tiff))
        try readBack(item) { written in
            let data = try #require(written.data(forType: png))
            #expect(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        }
        // With the toggle off the original goes as it is, its pixels as TIFF.
        #expect(GalleryDragPayload.item(for: path, removeSettings: false, cacheRoot: cache).types.contains(.tiff))
    }

    @Test func aCleanWebPProviderDeclaresThePNGItDelivers() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try webp()
        let provider = OutgoingImages.itemProvider(for: path, removeSettings: true, cacheRoot: cache)
        let declared = provider.registeredTypeIdentifiers.filter { $0 != OutgoingImages.privateUTType.identifier }
        #expect(declared == [UTType.png.identifier])
        let delivered: String? = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.png.identifier) { url, _ in
                continuation.resume(returning: url.flatMap {
                    CGImageSourceCreateWithURL($0 as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
                })
            }
        }
        #expect(delivered == UTType.png.identifier)
        let original = OutgoingImages.itemProvider(for: path, removeSettings: false, cacheRoot: cache)
        #expect(original.registeredTypeIdentifiers.contains(UTType.webP.identifier))
    }

    /// A receiver that reads the file URL and the pixels gets one clean copy.
    @Test func oneDropMakesOneCleanCopy() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try image()
        let png = NSPasteboard.PasteboardType(UTType.png.identifier)
        let item = GalleryDragPayload.item(for: path, removeSettings: true, cacheRoot: cache)
        try readBack(item) { written in
            let raw = try #require(written.string(forType: .fileURL))
            #expect(written.data(forType: png) != nil)
            #expect(written.string(forType: .fileURL) == raw)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).count == 1)
    }
}
