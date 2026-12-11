import AppKit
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
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let url = root.appendingPathComponent(name)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        return url.path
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
        #expect(item.string(forType: OutgoingImages.privatePathType) == path)
        #expect(item.string(forType: .fileURL) == URL(fileURLWithPath: path).absoluteString)
        // The pixels are lazy: declared on the item, read when a receiver asks.
        let png = NSPasteboard.PasteboardType(UTType.png.identifier)
        #expect(item.types.contains(png))
        try readBack(item) { written in
            let original = try Data(contentsOf: URL(fileURLWithPath: path))
            #expect(written.data(forType: png) == original)
        }
    }

    @Test func dragReadsThePrivatePathFirst() {
        let item = NSPasteboardItem()
        let cached = URL(fileURLWithPath: "/Users/me/Library/Caches/com.mlxbits.image-studio/Outgoing/x/a.png")
        item.setString(cached.absoluteString, forType: .fileURL)
        item.setString("/Users/me/original.png", forType: OutgoingImages.privatePathType)
        #expect(GalleryDragPayload.path(from: item) == "/Users/me/original.png")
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
            #expect(written.string(forType: OutgoingImages.privatePathType) == path)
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
        let path = try image()
        let provider = OutgoingImages.itemProvider(for: path, removeSettings: true)
        let resolved: [String] = await withCheckedContinuation { continuation in
            ImageDropResolver.resolve(providers: [provider]) { continuation.resume(returning: $0) }
        }
        #expect(resolved == [path])
    }
}
