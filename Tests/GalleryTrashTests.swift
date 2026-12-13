import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Moving gallery images to the Trash and back, with a temp folder standing in for the Trash.
@Suite("Gallery trash and restore")
struct GalleryTrashTests {
    private let root: URL
    private let trashDir: URL
    private let fm = FileManager.default

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("GalleryTrash-\(UUID().uuidString)")
        trashDir = root.appendingPathComponent("Trash")
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
    }

    private func write(_ name: String, in dir: URL, _ text: String = "x") throws -> URL {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Stand-in for `FileManager.trashItem`: moves into `trashDir` under a unique name.
    private func fakeTrash(_ url: URL) throws -> URL {
        let dest = trashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try fm.moveItem(at: url, to: dest)
        return dest
    }

    @Test func trashesTheImageAndItsSidecar() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        let sidecar = try write("a.json", in: root, "settings")

        let item = try GalleryTrash.trashImage(image, using: fakeTrash)

        #expect(!fm.fileExists(atPath: image.path))
        #expect(!fm.fileExists(atPath: sidecar.path))
        #expect(item.original == image)
        #expect(item.sidecar?.original == sidecar)
        #expect(fm.fileExists(atPath: item.trashed.path))
    }

    @Test func trashesAnImageWithoutASidecar() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)

        let item = try GalleryTrash.trashImage(image, using: fakeTrash)

        #expect(item.sidecar == nil)
        #expect(!fm.fileExists(atPath: image.path))
    }

    @Test func aFailedImageTrashKeepsTheSidecar() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        let sidecar = try write("a.json", in: root, "settings")
        struct Refused: Error {}

        #expect(throws: Refused.self) {
            try GalleryTrash.trashImage(image) { _ in throw Refused() }
        }
        #expect(fm.fileExists(atPath: image.path))
        #expect(fm.fileExists(atPath: sidecar.path))
    }

    @Test func restorePutsTheImageAndSidecarBack() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root, "pixels")
        let sidecar = try write("a.json", in: root, "settings")
        let item = try GalleryTrash.trashImage(image, using: fakeTrash)

        let result = GalleryTrash.restore([item])

        #expect(result.failures.isEmpty)
        #expect(result.restored == [item])
        #expect(try String(contentsOf: image, encoding: .utf8) == "pixels")
        #expect(try String(contentsOf: sidecar, encoding: .utf8) == "settings")
        #expect(!fm.fileExists(atPath: item.trashed.path))
    }

    @Test func restoreRecreatesAMissingFolder() throws {
        defer { try? fm.removeItem(at: root) }
        let board = root.appendingPathComponent("Board")
        let image = try write("a.png", in: board)
        let item = try GalleryTrash.trashImage(image, using: fakeTrash)
        try fm.removeItem(at: board)

        #expect(GalleryTrash.restore([item]).failures.isEmpty)
        #expect(fm.fileExists(atPath: image.path))
    }

    @Test func restoreRefusesATakenName() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root, "old")
        let item = try GalleryTrash.trashImage(image, using: fakeTrash)
        _ = try write("a.png", in: root, "new")

        let result = GalleryTrash.restore([item])

        #expect(result.failures == ["a.png"])
        #expect(result.restored.isEmpty)
        #expect(try String(contentsOf: image, encoding: .utf8) == "new")
        #expect(fm.fileExists(atPath: item.trashed.path))
    }

    @Test func restoreSkipsAnItemEmptiedFromTheTrash() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        let item = try GalleryTrash.trashImage(image, using: fakeTrash)
        try fm.removeItem(at: item.trashed)

        #expect(GalleryTrash.restore([item]).failures == ["a.png"])
    }

    /// Another image's settings at the sidecar's name would attach to the restored
    /// image, so the pair stays in the Trash together.
    @Test func aTakenSidecarNameKeepsThePairInTheTrash() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        _ = try write("a.json", in: root, "settings")
        let item = try GalleryTrash.trashImage(image, using: fakeTrash)
        let stray = try write("a.json", in: root, #"{"prompt":"someone else"}"#)

        #expect(GalleryTrash.restore([item]).failures == ["a.png"])
        #expect(!fm.fileExists(atPath: image.path))
        #expect(fm.fileExists(atPath: item.trashed.path))
        #expect(try fm.fileExists(atPath: #require(item.sidecar).trashed.path))
        #expect(try String(contentsOf: stray, encoding: .utf8) == #"{"prompt":"someone else"}"#)
    }

    @Test func aSidecarEmptiedFromTheTrashIsReportedButTheImageReturns() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        _ = try write("a.json", in: root, "settings")
        let item = try GalleryTrash.trashImage(image, using: fakeTrash)
        try fm.removeItem(at: #require(item.sidecar).trashed)

        let result = GalleryTrash.restore([item])
        #expect(result.failures == ["a.json"])
        #expect(result.restored == [item])
        #expect(fm.fileExists(atPath: image.path))
    }

    @Test func trashesAndRestoresAFolder() throws {
        defer { try? fm.removeItem(at: root) }
        let board = root.appendingPathComponent("Board")
        let image = try write("a.png", in: board)

        let item = try GalleryTrash.trashFolder(board, using: fakeTrash)
        #expect(item.isFolder)
        #expect(!fm.fileExists(atPath: board.path))

        #expect(GalleryTrash.restore([item]).failures.isEmpty)
        #expect(fm.fileExists(atPath: image.path))
    }

    @Test func anImageIsNotAFolder() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        #expect(try !GalleryTrash.trashImage(image, using: fakeTrash).isFolder)
    }

    // MARK: Strip Metadata keeps the original

    @Test func trashCopyLeavesTheFileAndTrashesACopyUnderItsName() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root, "original")

        let copy = try GalleryTrash.trashCopy(of: image, using: fakeTrash)

        #expect(try String(contentsOf: image, encoding: .utf8) == "original")
        #expect(try String(contentsOf: copy, encoding: .utf8) == "original")
        #expect(copy.lastPathComponent.hasSuffix("-a.png"))
        // The hidden holder folder is gone: only the image is left beside the Trash.
        let left = try fm.contentsOfDirectory(atPath: root.path).sorted()
        #expect(left == ["Trash", "a.png"])
    }

    private func isLocked(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0
    }

    /// Remove Prompt and Settings on a locked image: the copy in the Trash, and
    /// the hidden folder it passed through, carry no lock; the image keeps it.
    @Test func aCopyOfALockedImageIsUnlocked() throws {
        let image = try write("a.png", in: root, "original")
        #expect(chflags(image.path, UInt32(UF_IMMUTABLE)) == 0)
        defer {
            // Clear every flag a failing run may have left, then the folder.
            for name in fm.enumerator(atPath: root.path)?.compactMap({ $0 as? String }) ?? [] {
                _ = lchflags(root.appendingPathComponent(name).path, 0)
            }
            try? fm.removeItem(at: root)
        }

        let copy = try GalleryTrash.trashCopy(of: image, using: fakeTrash)

        #expect(!isLocked(copy))
        #expect(isLocked(image))
        #expect(try fm.contentsOfDirectory(atPath: root.path).sorted() == ["Trash", "a.png"])
        // Nothing stripped: the store removes the copy again, which a lock would refuse.
        try fm.removeItem(at: copy)
    }

    @Test func aRefusedTrashLeavesNoCopyBehind() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        struct Refused: Error {}

        #expect(throws: Refused.self) {
            try GalleryTrash.trashCopy(of: image) { _ in throw Refused() }
        }
        #expect(try fm.contentsOfDirectory(atPath: root.path).sorted() == ["Trash", "a.png"])
    }

    @Test func unstripPutsTheOriginalBackAndKeepsTheCurrentFlag() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root, "original")
        let copy = try GalleryTrash.trashCopy(of: image, using: fakeTrash)
        try Data("stripped".utf8).write(to: image)
        GalleryCulling.writeFlag(.pick, path: image.path)
        GalleryCulling.writeRating(4, path: image.path)
        let number = try #require(GalleryTrash.fileNumber(of: image.path))
        let stripped = StrippedImage(path: image.path, original: copy, fileNumber: number)

        let result = GalleryTrash.unstrip([stripped])

        #expect(result.restored == [stripped])
        #expect(result.failures.isEmpty)
        #expect(try String(contentsOf: image, encoding: .utf8) == "original")
        #expect(!fm.fileExists(atPath: copy.path))
        #expect(GalleryCulling.readFlag(path: image.path) == .pick)
        #expect(GalleryCulling.readRating(path: image.path) == 4)
    }

    @Test func unstripReportsAnOriginalEmptiedFromTheTrash() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root, "stripped")
        let gone = trashDir.appendingPathComponent("gone-a.png")

        let number = try #require(GalleryTrash.fileNumber(of: image.path))

        let result = GalleryTrash.unstrip([StrippedImage(path: image.path, original: gone, fileNumber: number)])

        #expect(result.restored.isEmpty)
        #expect(result.failures == ["a.png"])
        #expect(try String(contentsOf: image, encoding: .utf8) == "stripped")
    }

    /// A file that took the stripped image's name since (Finder, another tool)
    /// is never overwritten: the original stays in the Trash.
    @Test func unstripLeavesAFileThatTookTheName() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root, "original")
        let copy = try GalleryTrash.trashCopy(of: image, using: fakeTrash)
        try Data("stripped".utf8).write(to: image)
        let number = try #require(GalleryTrash.fileNumber(of: image.path))
        try fm.removeItem(at: image)
        _ = try write("a.png", in: root, "newcomer")

        let result = GalleryTrash.unstrip([StrippedImage(path: image.path, original: copy, fileNumber: number)])

        #expect(result.failures == ["a.png"])
        #expect(try String(contentsOf: image, encoding: .utf8) == "newcomer")
        #expect(fm.fileExists(atPath: copy.path))
    }

    @Test func trashedPathsCoverImagesAndEverythingUnderAFolder() {
        let image = TrashedItem(original: URL(fileURLWithPath: "/lib/a.png"), trashed: URL(fileURLWithPath: "/T/a.png"))
        let folder = TrashedItem(
            original: URL(fileURLWithPath: "/lib/Cats"), trashed: URL(fileURLWithPath: "/T/Cats"), isFolder: true
        )
        let paths = TrashedPaths([image, folder])

        #expect(paths.covers("/lib/a.png"))
        #expect(paths.covers("/lib/Cats/b.png"))
        #expect(!paths.covers("/lib/Cats2/c.png"))
        #expect(!paths.covers("/lib/d.png"))
    }

    // MARK: - A failed strip's copy in the Trash

    @Test func failedStripDiscardsTheCopyWhenTheImageIsInPlace() {
        #expect(GalleryTrash.failedStripCopy(before: 7, now: 7) == .discard)
    }

    @Test func failedStripReportsTheCopyWhenThePathIsEmpty() {
        #expect(GalleryTrash.failedStripCopy(before: 7, now: nil) == .onlyCopy)
    }

    @Test func failedStripKeepsTheCopyQuietlyWhenAnotherFileIsThere() {
        #expect(GalleryTrash.failedStripCopy(before: 7, now: 8) == .keep)
    }
}
