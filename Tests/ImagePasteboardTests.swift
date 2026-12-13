import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing

/// Library ▸ Copy Image / ⌘C: one pasteboard item per selected image, each with
/// the file URL and the pixels. Uses a private pasteboard, never the general one.
@MainActor
struct ImagePasteboardTests {
    /// A 1×1 lossy WebP.
    private static let webp = Data(base64Encoded: "UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoBAAEAAwA0JaQAA3AA/vuUAAA=")

    private let root = FakeRuntime.tempDirectory("ImagePasteboardTests")
    private let pasteboard = NSPasteboard(name: .init("ImagePasteboardTests-\(UUID().uuidString)"))

    private func file(_ name: String, _ data: Data) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// A real 1×1 image in `format`.
    private func image(_ format: NSBitmapImageRep.FileType) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: format, properties: [:]))
    }

    /// Returns once a copy to `board` has started: it has its ticket and the
    /// change count, and is cleaning off the main actor. The test then runs on,
    /// without suspending, until its next `await`, so the copy can't finish first.
    private func untilACopyStarts(on board: NSPasteboard) async {
        while ImagePasteboard.latestCopy[board.name] == nil {
            await Task.yield()
        }
    }

    @Test func removingSettingsPutsTheCleanCopyOnThePasteboard() async throws {
        let block = EmbeddedMetadata(
            userComment: #"{"prompt":"a fox"}"#, sourceType: .trainedAlgorithmicMedia, creatorTool: "T 1"
        )
        let png = try file("a.png", image(.png))
        #expect(ImageMetadataWriter.embed(block, at: png.path))
        let cache = root.appendingPathComponent("cache", isDirectory: true)

        let count = await ImagePasteboard.copyImages(
            atPaths: [png.path], removeSettings: true, cacheRoot: cache, to: pasteboard
        )

        #expect(count == 1)
        let items = try #require(pasteboard.pasteboardItems)
        let url = try #require(items[0].string(forType: .fileURL).flatMap(URL.init(string:)))
        #expect(url.path.hasPrefix(cache.path))
        // So the launch purge keeps it, from the clipboard's types alone.
        #expect(items[0].types.contains(OutgoingImages.clipboardCopyType))
        let bytes = try #require(items[0].data(forType: .png))
        let source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let exif = props?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifUserComment] == nil)
    }

    @Test func everyImageBecomesOneItemWithItsFileAndBytes() async throws {
        let pngBytes = try image(.png)
        let jpegBytes = try image(.jpeg)
        let png = try file("a.png", pngBytes)
        let jpeg = try file("b.jpg", jpegBytes)

        #expect(await ImagePasteboard.copyImages(atPaths: [png.path, jpeg.path], removeSettings: false, to: pasteboard) == 2)

        let items = try #require(pasteboard.pasteboardItems)
        #expect(items.count == 2)
        #expect(!items.contains { $0.types.contains(OutgoingImages.clipboardCopyType) })
        #expect(items.map { $0.string(forType: .fileURL) } == [png.absoluteString, jpeg.absoluteString])
        #expect(items[0].data(forType: .png) == pngBytes)
        #expect(items[1].data(forType: .init("public.jpeg")) == jpegBytes)
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        #expect(urls == [png, jpeg])
    }

    /// The pasteboard type comes from the file's contents, not its extension.
    @Test func aMislabelledFileIsDeclaredAsWhatItIs() async throws {
        let jpegBytes = try image(.jpeg)
        let named = try file("really-a-jpeg.png", jpegBytes)

        #expect(await ImagePasteboard.copyImages(atPaths: [named.path], removeSettings: false, to: pasteboard) == 1)

        let item = try #require(pasteboard.pasteboardItems?.first)
        #expect(item.data(forType: .init("public.jpeg")) == jpegBytes)
        #expect(item.data(forType: .png) == nil)
    }

    @Test func webpIsReencodedAsTIFF() async throws {
        let webp = try file("c.webp", #require(Self.webp))

        #expect(await ImagePasteboard.copyImages(atPaths: [webp.path], removeSettings: false, to: pasteboard) == 1)

        let item = try #require(pasteboard.pasteboardItems?.first)
        #expect(item.string(forType: .fileURL) == webp.absoluteString)
        #expect(item.data(forType: .init("org.webmproject.webp")) == nil)
        let tiff = try #require(item.data(forType: .tiff))
        #expect(NSBitmapImageRep(data: tiff)?.pixelsWide == 1)
    }

    @Test func unreadableImagesAreSkipped() async throws {
        let png = try file("a.png", image(.png))
        let missing = root.appendingPathComponent("gone.png").path
        let corruptPNG = try file("d.png", Data("not-an-image".utf8))
        let corruptWebP = try file("e.webp", Data("not-an-image".utf8))

        let paths = [missing, png.path, corruptPNG.path, corruptWebP.path]
        #expect(await ImagePasteboard.copyImages(atPaths: paths, removeSettings: false, to: pasteboard) == 1)
        #expect(pasteboard.pasteboardItems?.map { $0.string(forType: .fileURL) } == [png.absoluteString])
    }

    /// A clean copy goes when the clipboard moves on, so pasting one in the app
    /// saves its pixels to a file of the paste's own.
    @Test func pastingACleanCopyKeepsItsPixelsNotItsPath() async throws {
        let png = try file("a.png", image(.png))
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        #expect(await ImagePasteboard.copyImages(
            atPaths: [png.path], removeSettings: true, cacheRoot: cache, to: pasteboard
        ) == 1)
        let prefix = "ImagePasteboardTests-\(UUID().uuidString)"

        let pasted = try #require(try ImagePasteboard.pastedImagePath(
            tempPrefix: prefix, from: pasteboard, cacheRoot: cache
        ))
        defer { try? FileManager.default.removeItem(atPath: pasted) }

        #expect(!pasted.hasPrefix(cache.path))
        #expect((pasted as NSString).lastPathComponent.hasPrefix(prefix))
    }

    /// Pasting raw pixels twice in one second keeps both images: the second
    /// paste must not overwrite the file the first one's path points at.
    /// A copied TIFF (or HEIC) file pastes as a PNG mflux can read (HIG-W6-10).
    @Test func pastedTIFFFileBecomesPNG() throws {
        let tiff = try TestImages.write("copied.tiff", in: root, .tiff)
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: tiff) as NSURL])
        let pasted = try #require(try ImagePasteboard.pastedImagePath(tempPrefix: "ImagePasteboardTests", from: pasteboard))
        defer { try? FileManager.default.removeItem(atPath: pasted) }
        #expect(pasted != tiff)
        #expect(pasted.hasSuffix(".png"))
    }

    @Test func twoPastedImagesInOneSecondGetTheirOwnFiles() throws {
        pasteboard.clearContents()
        try pasteboard.setData(image(.png), forType: .png)
        let prefix = "ImagePasteboardTests-\(UUID().uuidString)"
        func paste() throws -> String {
            try #require(try ImagePasteboard.pastedImagePath(tempPrefix: prefix, from: pasteboard))
        }
        let first = try paste()
        let second = try paste()
        defer {
            try? FileManager.default.removeItem(atPath: first)
            try? FileManager.default.removeItem(atPath: second)
        }
        #expect(first != second)
    }

    @Test func nothingReadableLeavesThePasteboardAlone() async throws {
        let corrupt = try file("d.png", Data("not-an-image".utf8))
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)

        #expect(await ImagePasteboard.copyImages(atPaths: [corrupt.path], removeSettings: false, to: pasteboard) == 0)
        #expect(pasteboard.string(forType: .string) == "before")
    }

    /// Two copies in flight: the later one's images end up on the pasteboard,
    /// whichever finishes cleaning first.
    @Test func aLaterCopyWinsOverAnEarlierOne() async throws {
        let png = try file("a.png", image(.png))
        let jpeg = try file("b.jpg", image(.jpeg))
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        let board = pasteboard
        let first = Task { @MainActor in
            await ImagePasteboard.copyImages(
                atPaths: [png.path, png.path, png.path], removeSettings: true, cacheRoot: cache, to: board
            )
        }
        await untilACopyStarts(on: board)
        let second = await ImagePasteboard.copyImages(atPaths: [jpeg.path], removeSettings: false, to: pasteboard)
        let earlier = await first.value

        #expect(second == 1)
        #expect(earlier == nil)
        #expect(pasteboard.pasteboardItems?.map { $0.string(forType: .fileURL) } == [jpeg.absoluteString])
    }

    /// A copy to another pasteboard (a drag, a share) doesn't stop this one.
    @Test func aCopyToAnotherPasteboardLeavesThisOneAlone() async throws {
        let png = try file("a.png", image(.png))
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        let other = NSPasteboard(name: .init("ImagePasteboardTests-other-\(UUID().uuidString)"))
        defer { other.releaseGlobally() }
        let board = pasteboard
        let copy = Task { @MainActor in
            await ImagePasteboard.copyImages(atPaths: [png.path], removeSettings: true, cacheRoot: cache, to: board)
        }
        await untilACopyStarts(on: board)

        #expect(await ImagePasteboard.copyImages(atPaths: [png.path], removeSettings: false, to: other) == 1)
        #expect(await copy.value == 1)
    }

    /// Anything written to the pasteboard while a copy cleans (Copy Prompt,
    /// text copied in another app) stays: the copy gives way, with no alert.
    @Test func aWriteDuringTheCleanIsKept() async throws {
        let png = try file("a.png", image(.png))
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        let board = pasteboard
        let copy = Task { @MainActor in
            await ImagePasteboard.copyImages(atPaths: [png.path], removeSettings: true, cacheRoot: cache, to: board)
        }
        await untilACopyStarts(on: board)
        pasteboard.clearContents()
        pasteboard.setString("a prompt", forType: .string)

        #expect(await copy.value == nil)
        #expect(pasteboard.string(forType: .string) == "a prompt")
        #expect(pasteboard.string(forType: .fileURL) == nil)
    }
}
