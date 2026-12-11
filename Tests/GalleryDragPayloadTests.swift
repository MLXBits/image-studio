import AppKit
@testable import MLXBits_Image_Studio
import Testing
import UniformTypeIdentifiers

@Suite("Gallery drag payload")
struct GalleryDragPayloadTests {
    private let root = FakeRuntime.tempDirectory("GalleryDragPayloadTests")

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

    @Test func dragCarriesThePrivatePathAndTheOriginalFile() throws {
        let path = try image()
        let item = GalleryDragPayload.item(for: path, removeSettings: false)
        #expect(item.string(forType: OutgoingImages.privatePathType) == path)
        #expect(item.string(forType: .fileURL) == URL(fileURLWithPath: path).absoluteString)
        #expect(item.data(forType: NSPasteboard.PasteboardType(UTType.png.identifier)) != nil)
    }

    @Test func dragReadsThePrivatePathFirst() {
        let item = NSPasteboardItem()
        item.setString("/Library/Caches/Outgoing/x/a.png", forType: .fileURL)
        item.setString("/Users/me/original.png", forType: OutgoingImages.privatePathType)
        #expect(GalleryDragPayload.path(from: item) == "/Users/me/original.png")
    }

    @Test func removingSettingsDoesNotPutTheOriginalOnFileURLEagerly() throws {
        let path = try image()
        let item = GalleryDragPayload.item(for: path, removeSettings: true)
        let board = NSPasteboard(name: .init("test-\(UUID())"))
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.writeObjects([item]))
        let written = try #require(board.pasteboardItems?.first)
        #expect(written.types.contains(.fileURL))
        let raw = try #require(written.string(forType: .fileURL))
        let resolved = try #require(URL(string: raw))
        #expect(resolved.path.hasPrefix(OutgoingImages.cacheRoot.path))
        #expect(resolved.path != path)
        // In the app the drop still resolves to the original.
        #expect(written.string(forType: OutgoingImages.privatePathType) == path)
        // The lazy provider must outlive the write.
        withExtendedLifetime(item) {}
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
