import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing
import UniformTypeIdentifiers

/// What leaves the app: the original as it is, or a clean copy in the cache.
/// Every test passes its own cache root, so the real Caches folder is never touched.
struct OutgoingImagesTests {
    private let root = FakeRuntime.tempDirectory("OutgoingImagesTests")
    private let fm = FileManager.default

    private var cache: URL {
        root.appendingPathComponent("cache", isDirectory: true)
    }

    /// A real 4×4 image in `format`, carrying a prompt in its metadata.
    private func image(_ name: String, _ format: NSBitmapImageRep.FileType = .png) throws -> String {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let url = root.appendingPathComponent(name)
        try #require(rep.representation(using: format, properties: [:])).write(to: url)
        let block = EmbeddedMetadata(
            userComment: #"{"prompt":"a fox"}"#, sourceType: .trainedAlgorithmicMedia, creatorTool: "T 1"
        )
        #expect(ImageMetadataWriter.embed(block, at: url.path))
        return url.path
    }

    private func userComment(_ path: String) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return nil }
        return exif[kCGImagePropertyExifUserComment] as? String
    }

    @Test func keepingSettingsHandsOverTheOriginal() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")

        let url = OutgoingImages.file(for: path, removeSettings: false, cacheRoot: cache)

        #expect(url == URL(fileURLWithPath: path))
        #expect(!fm.fileExists(atPath: cache.path))
    }

    @Test func removingSettingsMakesACleanCopyInTheCache() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        let original = try Data(contentsOf: URL(fileURLWithPath: path))

        let url = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))

        #expect(url.path.hasPrefix(cache.path))
        #expect(url.lastPathComponent == "a.png")
        #expect(userComment(url.path) == nil)
        #expect(userComment(path) != nil)
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == original)
    }

    @Test func aCopyThatCannotBeCleanedBecomesAMetadataFreePNG() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.jpg", .jpeg)
        #expect(userComment(path) != nil)

        let refuse: (String, URL) -> Bool = { _, _ in false }
        let url = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache, cleanCopy: refuse))

        #expect(url.path.hasPrefix(cache.path))
        #expect(url.lastPathComponent == "a.png")
        #expect(userComment(url.path) == nil)
        let type = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
        #expect(type == "public.png")
    }

    @Test func theFallbackPNGKeepsProvenanceFromTheSidecarButNoPrompt() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.jpg", .jpeg)
        try Data(#"{"prompt":"secret fox"}"#.utf8).write(to: MetadataSidecar.sidecarURL(for: path))
        let refuse: (String, URL) -> Bool = { _, _ in false }

        let url = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache, cleanCopy: refuse))

        #expect(userComment(url.path) == nil)
        let bytes = try Data(contentsOf: url)
        #expect(bytes.range(of: Data("secret fox".utf8)) == nil)
        #expect(ImageMetadataWriter.existingSourceType(at: url.path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
    }

    @Test func anUnreadableSidecarLeavesNothingInTheCache() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.jpg", .jpeg)
        try Data("not json".utf8).write(to: MetadataSidecar.sidecarURL(for: path))
        let refuse: (String, URL) -> Bool = { _, _ in false }

        let url = OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache, cleanCopy: refuse)

        #expect(url == nil)
        #expect(((try? fm.contentsOfDirectory(atPath: cache.path)) ?? []).isEmpty)
    }

    @Test func aPNGThatCannotBeCleanedYieldsNothing() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")

        let refuse: (String, URL) -> Bool = { _, _ in false }
        let url = OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache, cleanCopy: refuse)

        #expect(url == nil)
        let folders = (try? fm.contentsOfDirectory(atPath: cache.path)) ?? []
        #expect(folders.allSatisfy { (try? fm.contentsOfDirectory(atPath: cache.appendingPathComponent($0).path))?.isEmpty ?? true })
    }

    @Test func purgeEmptiesTheCache() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        _ = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))

        OutgoingImages.purge(cacheRoot: cache, before: .distantFuture)

        #expect((try? fm.contentsOfDirectory(atPath: cache.path))?.isEmpty ?? true)
        #expect(fm.fileExists(atPath: path))
    }

    /// The launch purge runs in the background: a copy handed over since the
    /// launch, which another app may be reading, stays.
    @Test func purgeKeepsCopiesMadeSinceTheCutoff() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        let old = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))
        let new = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))
        let oldFolder = old.deletingLastPathComponent()
        try fm.setAttributes([.creationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: oldFolder.path)

        OutgoingImages.purge(cacheRoot: cache, before: Date(timeIntervalSinceNow: -60))

        #expect(!fm.fileExists(atPath: oldFolder.path))
        #expect(fm.fileExists(atPath: new.path))
        #expect(fm.fileExists(atPath: cache.path))
    }

    /// A HEIC with the toggle on is handed over as a fresh PNG, and declared
    /// as one: ImageIO can't always take every block out of a HEIC.
    @Test func aCleanHEICIsDeclaredAndDeliveredAsPNG() throws {
        defer { try? fm.removeItem(at: root) }
        let png = try image("src.png")
        let heic = root.appendingPathComponent("a.heic")
        let source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: png) as CFURL, nil))
        let dest = try #require(CGImageDestinationCreateWithURL(heic as CFURL, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImageFromSource(dest, source, 0, nil)
        #expect(CGImageDestinationFinalize(dest))
        let block = EmbeddedMetadata(
            userComment: #"{"prompt":"a fox"}"#, sourceType: .trainedAlgorithmicMedia, creatorTool: "T 1"
        )
        #expect(ImageMetadataWriter.embed(block, at: heic.path))

        #expect(OutgoingImages.deliveredType(for: heic.path, removeSettings: false) == .heic)
        #expect(OutgoingImages.deliveredType(for: heic.path, removeSettings: true) == .png)
        let url = try #require(OutgoingImages.file(for: heic.path, removeSettings: true, cacheRoot: cache))
        let type = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
        #expect(type == UTType.png.identifier)
        #expect(url.lastPathComponent == "a.png")
        #expect(userComment(url.path) == nil)
        let provider = OutgoingImages.itemProvider(for: heic.path, removeSettings: true, cacheRoot: cache)
        #expect(provider.registeredTypeIdentifiers.contains(UTType.png.identifier))
        #expect(!provider.registeredTypeIdentifiers.contains(UTType.heic.identifier))
    }

    @Test func aHEICNamedPNGStillGoesOutAsAPNG() throws {
        defer { try? fm.removeItem(at: root) }
        let png = try image("src.png")
        let misnamed = root.appendingPathComponent("b.png")
        let source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: png) as CFURL, nil))
        let dest = try #require(
            CGImageDestinationCreateWithURL(misnamed as CFURL, UTType.heic.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImageFromSource(dest, source, 0, nil)
        #expect(CGImageDestinationFinalize(dest))

        #expect(OutgoingImages.deliveredType(for: misnamed.path, removeSettings: true) == .png)
        let url = try #require(OutgoingImages.file(for: misnamed.path, removeSettings: true, cacheRoot: cache))
        let type = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
        #expect(type == UTType.png.identifier)
    }
}
