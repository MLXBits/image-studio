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
        let path = try TestImages.write(name, in: root, format)
        #expect(ImageMetadataWriter.embed(TestImages.foxBlock, at: path))
        return path
    }

    /// A 4×4 HEIC at `name` (whatever its extension), carrying a prompt unless `embedding` is false.
    private func heic(_ name: String, orientation: Int? = nil, embedding: Bool = true) throws -> String {
        let url = root.appendingPathComponent(name)
        let props: [CFString: Any] = orientation.map { [kCGImagePropertyOrientation: $0] } ?? [:]
        try TestImages.write(TestImages.bitmap(), to: url, type: UTType.heic.identifier, properties: props)
        if embedding {
            #expect(ImageMetadataWriter.embed(TestImages.foxBlock, at: url.path))
        }
        return url.path
    }

    private func userComment(_ path: String) -> String? {
        TestImages.userComment(path)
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

    /// A PNG or JPEG is declared as itself before the copy is made, so one
    /// whose clean fails is not swapped for a file of another type.
    @Test(arguments: [("a.png", NSBitmapImageRep.FileType.png), ("a.jpg", .jpeg)])
    func aCopyThatCannotBeCleanedYieldsNothing(name: String, format: NSBitmapImageRep.FileType) throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image(name, format)

        let refuse: (String, URL) -> Bool = { _, _ in false }
        let url = OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache, cleanCopy: refuse)

        #expect(url == nil)
        let folders = (try? fm.contentsOfDirectory(atPath: cache.path)) ?? []
        #expect(folders.allSatisfy { (try? fm.contentsOfDirectory(atPath: cache.appendingPathComponent($0).path))?.isEmpty ?? true })
    }

    @Test func theFreshPNGKeepsProvenanceFromTheSidecarButNoPrompt() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try heic("a.heic")
        try Data(#"{"prompt":"secret fox","imagePath":"/in.png"}"#.utf8).write(to: MetadataSidecar.sidecarURL(for: path))

        let url = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))

        #expect(userComment(url.path) == nil)
        let bytes = try Data(contentsOf: url)
        #expect(bytes.range(of: Data("secret fox".utf8)) == nil)
        #expect(ImageMetadataWriter.existingSourceType(at: url.path) == DigitalSourceType.compositeWithTrainedAlgorithmicMedia.uri)
    }

    /// No sidecar: the original's own AI tag goes with it, and nothing else.
    @Test func theFreshPNGKeepsTheProvenanceOfAnImageWithNoSidecar() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try heic("a.heic")

        let url = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))

        #expect(userComment(url.path) == nil)
        #expect(ImageMetadataWriter.existingSourceType(at: url.path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
    }

    @Test func theFreshPNGKeepsTheOrientation() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try heic("a.heic", orientation: 6)

        let url = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(props?[kCGImagePropertyOrientation] as? Int == 6)
    }

    @Test func anUnreadableSidecarLeavesNothingInTheCache() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try heic("a.heic")
        try Data("not json".utf8).write(to: MetadataSidecar.sidecarURL(for: path))

        let url = OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache)

        #expect(url == nil)
        #expect(((try? fm.contentsOfDirectory(atPath: cache.path)) ?? []).isEmpty)
    }

    @Test func purgeEmptiesTheCache() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        _ = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))

        OutgoingImages.purge(cacheRoot: cache, before: .distantFuture)

        #expect((try? fm.contentsOfDirectory(atPath: cache.path))?.isEmpty ?? true)
        #expect(fm.fileExists(atPath: path))
    }

    /// The clipboard outlives a quit: the copy it holds stays for a paste.
    @Test func purgeKeepsTheCopyOnTheClipboard() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        let copied = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))
        let other = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))

        OutgoingImages.purge(cacheRoot: cache, before: .distantFuture, keeping: [copied])

        #expect(fm.fileExists(atPath: copied.path))
        #expect(!fm.fileExists(atPath: other.deletingLastPathComponent().path))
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
        let file = try heic("a.heic")

        #expect(OutgoingImages.deliveredType(for: file, removeSettings: false) == .heic)
        #expect(OutgoingImages.deliveredType(for: file, removeSettings: true) == .png)
        let url = try #require(OutgoingImages.file(for: file, removeSettings: true, cacheRoot: cache))
        let type = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
        #expect(type == UTType.png.identifier)
        #expect(url.lastPathComponent == "a.png")
        #expect(userComment(url.path) == nil)
        let provider = OutgoingImages.itemProvider(for: file, removeSettings: true, cacheRoot: cache)
        #expect(provider.registeredTypeIdentifiers.contains(UTType.png.identifier))
        #expect(!provider.registeredTypeIdentifiers.contains(UTType.heic.identifier))
    }

    @Test func aHEICNamedPNGStillGoesOutAsAPNG() throws {
        defer { try? fm.removeItem(at: root) }
        let misnamed = try URL(fileURLWithPath: heic("b.png", embedding: false))

        #expect(OutgoingImages.deliveredType(for: misnamed.path, removeSettings: true) == .png)
        let url = try #require(OutgoingImages.file(for: misnamed.path, removeSettings: true, cacheRoot: cache))
        let type = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
        #expect(type == UTType.png.identifier)
    }
}
