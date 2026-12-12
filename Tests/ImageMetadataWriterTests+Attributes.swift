import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing

/// What a rewrite keeps of the file itself, and what a clean copy sheds.
extension ImageMetadataWriterTests {
    private static let userTagsAttr = "com.apple.metadata:_kMDItemUserTags"
    private static let otherAttr = "com.example.other"

    private func hasAttribute(_ name: String, _ path: String) -> Bool {
        getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    private func setAttribute(_ name: String, _ value: Data, _ path: String) {
        let result = value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
        #expect(result == 0)
    }

    private func posixPermissions(_ path: String) throws -> Int? {
        try fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    }

    /// Cull flags, ratings and Finder tags are never exported: the copy sheds
    /// them, whether or not it needed a rewrite. Other attributes are the
    /// system's (quarantine, provenance) and stay.
    @Test func cleanCopyCarriesNoFlagRatingOrTags() throws {
        defer { try? fm.removeItem(at: root) }
        let tagged = try comfyImage("tagged.png") // needs a rewrite
        let plain = try image("plain.png")
        #expect(ImageMetadataWriter.clean(at: plain)) // already clean: the copy is not rewritten
        let outgoing = root.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: outgoing, withIntermediateDirectories: true)
        let tags = try PropertyListSerialization.data(fromPropertyList: ["Red\n6"], format: .binary, options: 0)

        for path in [tagged, plain] {
            GalleryCulling.writeFlag(.pick, path: path)
            GalleryCulling.writeRating(4, path: path)
            setAttribute(Self.userTagsAttr, tags, path)
            setAttribute(Self.otherAttr, Data("keep".utf8), path)
            let copy = outgoing.appendingPathComponent((path as NSString).lastPathComponent).path

            #expect(ImageMetadataWriter.cleanCopy(of: path, to: URL(fileURLWithPath: copy)))

            #expect(GalleryCulling.readFlag(path: copy) == nil)
            #expect(GalleryCulling.readRating(path: copy) == 0)
            #expect(!hasAttribute(Self.userTagsAttr, copy))
            #expect(hasAttribute(Self.otherAttr, copy))
            #expect(GalleryCulling.readFlag(path: path) == .pick)
            #expect(GalleryCulling.readRating(path: path) == 4)
            #expect(hasAttribute(Self.userTagsAttr, path))
        }
    }

    /// The rewrite replaces the file's contents, not the file: a flag set while
    /// the image was being embedded, its rating and its permissions all stay.
    @Test func writesKeepTheFlagRatingAndPermissions() throws {
        defer { try? fm.removeItem(at: root) }
        for path in try [image("a.png"), image("a.jpg", .jpeg)] {
            GalleryCulling.writeFlag(.reject, path: path)
            GalleryCulling.writeRating(2, path: path)
            try fm.setAttributes([.posixPermissions: 0o640], ofItemAtPath: path)

            #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
            #expect(GalleryCulling.readFlag(path: path) == .reject)
            #expect(GalleryCulling.readRating(path: path) == 2)
            #expect(try posixPermissions(path) == 0o640)

            #expect(ImageMetadataWriter.clean(at: path))
            #expect(GalleryCulling.readFlag(path: path) == .reject)
            #expect(GalleryCulling.readRating(path: path) == 2)
            #expect(try posixPermissions(path) == 0o640)
        }
    }

    /// On a volume that cannot swap files (exFAT, SMB), the rewrite renames
    /// over the image instead, still keeping the file's attributes and still
    /// refusing to bring back a deleted one.
    @Test func withoutSwapTheRewriteRenamesAndKeepsTheFile() throws {
        defer { try? fm.removeItem(at: root) }
        let noSwap: (String, String) -> Int32 = { _, _ in ENOTSUP }
        let path = try image("a.png")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        GalleryCulling.writeFlag(.reject, path: path)
        GalleryCulling.writeRating(2, path: path)
        try fm.setAttributes([.posixPermissions: 0o640, .modificationDate: date], ofItemAtPath: path)
        let new = try PNGChunks.assemble(PNGChunks.inserting(
            [PNGChunks.textChunk(keyword: "Comment", text: "new")], into: chunks(path)
        ))

        #expect(ImageMetadataWriter.replaceContents(of: path, with: new, swap: noSwap))

        #expect(try bytes(path) == new)
        #expect(GalleryCulling.readFlag(path: path) == .reject)
        #expect(GalleryCulling.readRating(path: path) == 2)
        #expect(try posixPermissions(path) == 0o640)
        #expect(try fm.attributesOfItem(atPath: path)[.modificationDate] as? Date == date)
        #expect(try fm.contentsOfDirectory(atPath: root.path) == ["a.png"]) // no sibling left

        try fm.removeItem(atPath: path)
        #expect(!ImageMetadataWriter.replaceContents(of: path, with: new, swap: noSwap))
        #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)

        // Any other swap failure is final.
        let other = try image("b.png")
        let before = try bytes(other)
        #expect(!ImageMetadataWriter.replaceContents(of: other, with: new) { _, _ in EIO })
        #expect(try bytes(other) == before)
        #expect(try fm.contentsOfDirectory(atPath: root.path) == ["b.png"])
    }

    /// An image trashed while its metadata was being rebuilt stays gone.
    @Test func aFileDeletedBeforeTheWriteIsNotRecreated() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        let data = try bytes(path)
        try fm.removeItem(atPath: path)

        #expect(!ImageMetadataWriter.replaceContents(of: path, with: data))

        #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    /// A write meant for one file never lands in another that has taken its
    /// name, on a volume that swaps and on one that can't.
    @Test func aWriteForAReplacedFileLeavesItAlone() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        let before = try bytes(path)
        let new = try PNGChunks.assemble(PNGChunks.inserting(
            [PNGChunks.textChunk(keyword: "Comment", text: "new")], into: chunks(path)
        ))
        let other = try #require(GalleryTrash.fileNumber(of: path)) + 1
        let noSwap: (String, String) -> Int32 = { _, _ in ENOTSUP }
        let swap: (String, String) -> Int32 = { renamex_np($0, $1, UInt32(RENAME_SWAP)) == 0 ? 0 : errno }
        for mover in [swap, noSwap] {
            #expect(!ImageMetadataWriter.replaceContents(of: path, with: new, expecting: other, swap: mover))
            #expect(try bytes(path) == before)
            #expect(try fm.contentsOfDirectory(atPath: root.path) == ["a.png"])
        }
    }

    /// Remove Prompt and Settings always leaves a new file, even for an image
    /// clean already, so a run's embed still pending for it writes nothing.
    @Test func aStripTurnsAwayAPendingEmbed() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        #expect(ImageMetadataWriter.clean(at: path))
        let landed = try #require(GalleryTrash.fileNumber(of: path))
        #expect(ImageMetadataWriter.clean(at: path))
        #expect(GalleryTrash.fileNumber(of: path) == landed) // nothing to change: not rewritten

        #expect(stripImageMetadata(atPath: path))
        #expect(GalleryTrash.fileNumber(of: path) != landed)
        #expect(!ImageMetadataWriter.embed(block("a fox"), at: path, onlyIfFile: landed))
        #expect(try chunks(path, "eXIf").isEmpty)
    }

    /// A C2PA manifest can carry the prompt: a clean removes it.
    @Test func aCleanRemovesAC2PAManifest() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        let manifest = PNGChunks.make(type: "caBX", payload: Data("jumbf: a fox in the snow".utf8))
        try PNGChunks.assemble(PNGChunks.inserting([manifest], into: chunks(path)))
            .write(to: URL(fileURLWithPath: path))

        #expect(ImageMetadataWriter.clean(at: path))

        #expect(try chunks(path, "caBX").isEmpty)
    }

    @Test func writesKeepTheModificationDate() throws {
        defer { try? fm.removeItem(at: root) }
        let png = try image("a.png")
        let jpeg = try image("a.jpg", .jpeg)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for path in [png, jpeg] {
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: path)

            #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
            #expect(try fm.attributesOfItem(atPath: path)[.modificationDate] as? Date == date)
            #expect(ImageMetadataWriter.clean(at: path))
            #expect(try fm.attributesOfItem(atPath: path)[.modificationDate] as? Date == date)
        }
    }

    @Test func stripKeepsTheFlagAndRating() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try comfyImage("a.png")
        GalleryCulling.writeFlag(.pick, path: path)
        GalleryCulling.writeRating(3, path: path)

        #expect(stripImageMetadata(atPath: path))

        #expect(try chunks(path, "tEXt").isEmpty)
        #expect(GalleryCulling.readFlag(path: path) == .pick)
        #expect(GalleryCulling.readRating(path: path) == 3)
    }
}

/// A locked image (Finder's Locked, the `uchg` flag): a rewrite in place fails
/// and leaves no temp file behind, and a copy made from it is not locked. Every
/// test clears the flags it set before removing its temp folder.
struct LockedFileTests {
    let root = FakeRuntime.tempDirectory("LockedFileTests")
    let fm = FileManager.default

    /// A 4×4 PNG carrying a prompt, beside a sidecar.
    func image(_ name: String) throws -> String {
        let path = try TestImages.write(name, in: root)
        #expect(ImageMetadataWriter.embed(TestImages.foxBlock, at: path))
        try Data(#"{"prompt":"a fox"}"#.utf8).write(to: MetadataSidecar.sidecarURL(for: path))
        return path
    }

    func lock(_ path: String) {
        #expect(chflags(path, UInt32(UF_IMMUTABLE)) == 0)
    }

    func isLocked(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0
    }

    /// Clears every flag under `root`, then removes it: a locked file left by a
    /// failing run would otherwise keep the folder.
    func cleanUp() {
        if let files = fm.enumerator(atPath: root.path) {
            for case let name as String in files {
                _ = lchflags(root.appendingPathComponent(name).path, 0)
            }
        }
        try? fm.removeItem(at: root)
    }

    func listing(_ folder: URL) throws -> Set<String> {
        try Set(fm.contentsOfDirectory(atPath: folder.path))
    }

    @Test func aLockedOriginalFailsCleanlyAndLeavesNoTemp() throws {
        defer { cleanUp() }
        let path = try image("a.png")
        let before = try Data(contentsOf: URL(fileURLWithPath: path))
        let files = try listing(root)
        lock(path)
        defer { _ = chflags(path, 0) }
        let block = EmbeddedMetadata(userComment: nil, sourceType: .trainedAlgorithmicMedia, creatorTool: "T 2")

        #expect(!ImageMetadataWriter.clean(at: path))
        #expect(!ImageMetadataWriter.embed(block, at: path))

        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == before)
        #expect(isLocked(path))
        #expect(try listing(root) == files)
    }

    @Test func aCleanCopyOfALockedSourceIsUnlocked() throws {
        defer { cleanUp() }
        let path = try image("a.png")
        lock(path)
        defer { _ = chflags(path, 0) }
        let out = root.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let copy = out.appendingPathComponent("a.png")

        #expect(ImageMetadataWriter.cleanCopy(of: path, to: copy))

        #expect(!isLocked(copy.path))
        #expect(try listing(out) == ["a.png"])
        #expect(isLocked(path))
    }

    @Test func exportingALockedSourceLeavesAnUnlockedFile() throws {
        defer { cleanUp() }
        let path = try image("a.png")
        lock(path)
        defer { _ = chflags(path, 0) }
        let out = root.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        for (name, include) in [("ticked.png", true), ("clear.png", false)] {
            let url = out.appendingPathComponent(name)

            #expect(ImageExporter.export(path, to: url, format: .png, includeSettings: include), "\(name)")

            #expect(fm.fileExists(atPath: url.path) && !isLocked(url.path), "\(name)")
        }
        #expect(try listing(out) == ["ticked.png", "clear.png"])

        let outgoing = try #require(OutgoingImages.file(for: path, removeSettings: true, cacheRoot: cache))
        #expect(!isLocked(outgoing.path))
        #expect(isLocked(path))
    }
}
