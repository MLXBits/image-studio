import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The gallery store's undoable changes, in a temp library with its own
/// thumbnail folder. Nothing here moves a file to the real Trash.
@MainActor
struct GalleryUndoTests {
    private let root: URL
    private let fm = FileManager.default
    private let gallery = GalleryStore()

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("GalleryUndo-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        gallery.activate(thumbnailDirectory: root.appendingPathComponent(".thumbs"))
    }

    private func write(_ name: String, in dir: URL, _ text: String = "x") throws -> URL {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func item(_ url: URL, board: String = "Default") -> GalleryItem {
        GalleryItem(id: UUID(), path: url.path, board: board, modifiedAt: Date(), searchHaystack: "")
    }

    private func undoManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    // MARK: Moves

    @Test func aMoveReversedPutsTheImageAndSidecarBack() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        _ = try write("a.json", in: root, "settings")

        let moves = gallery.moveItems([item(image)], toBoard: "Board", outputDir: root.path)
        let moved = root.appendingPathComponent("Board/a.png")
        #expect(moves == [GalleryMove(from: image, to: moved)])
        #expect(fm.fileExists(atPath: moved.path))

        let back = gallery.perform(moves.map(\.reversed), outputDir: root.path)

        #expect(back == [GalleryMove(from: moved, to: image)])
        #expect(fm.fileExists(atPath: image.path))
        #expect(try String(contentsOf: root.appendingPathComponent("a.json"), encoding: .utf8) == "settings")
        #expect(!fm.fileExists(atPath: moved.path))
    }

    @Test func anImageAlreadyOnTheBoardIsNotMoved() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root.appendingPathComponent("Board"))

        #expect(gallery.moveItems([item(image, board: "Board")], toBoard: "Board", outputDir: root.path).isEmpty)
    }

    @Test func aLockedImageIsSkippedAndReported() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        gallery.lockedPaths = [image.path]

        #expect(gallery.moveItems([item(image)], toBoard: "Board", outputDir: root.path).isEmpty)
        #expect(fm.fileExists(atPath: image.path))
        #expect(gallery.refusal?.contains("a.png") == true)
        #expect(gallery.alert == nil)
    }

    // MARK: Redo of a trash

    @Test func redoLeavesAnImageFlaggedAsAPickSinceTheUndo() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        GalleryCulling.writeFlag(.pick, path: image.path)

        let again = gallery.trashAgain([TrashedItem(original: image, trashed: image)], outputDir: root.path)

        #expect(again.isEmpty)
        #expect(fm.fileExists(atPath: image.path))
        #expect(gallery.refusal?.contains("a.png") == true)
    }

    @Test func redoLeavesAnImagePutInADropAreaSinceTheUndo() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        gallery.lockedPaths = [image.path]

        #expect(gallery.trashAgain([TrashedItem(original: image, trashed: image)], outputDir: root.path).isEmpty)
        #expect(fm.fileExists(atPath: image.path))
    }

    // MARK: Flags and ratings

    @Test func undoPutsBackEachImagesOwnFlag() throws {
        defer { try? fm.removeItem(at: root) }
        let picked = try write("a.png", in: root)
        let plain = try write("b.png", in: root)
        GalleryCulling.writeFlag(.pick, path: picked.path)
        var pickedItem = item(picked)
        pickedItem.flag = .pick
        let manager = undoManager()

        manager.beginUndoGrouping()
        gallery.setFlag(.reject, for: [pickedItem, item(plain)], undoManager: manager)
        manager.endUndoGrouping()
        #expect(GalleryCulling.readFlag(path: picked.path) == .reject)
        #expect(GalleryCulling.readFlag(path: plain.path) == .reject)
        #expect(manager.undoActionName == "Reject")

        manager.undo()
        #expect(GalleryCulling.readFlag(path: picked.path) == .pick)
        #expect(GalleryCulling.readFlag(path: plain.path) == nil)

        manager.redo()
        #expect(GalleryCulling.readFlag(path: picked.path) == .reject)
        #expect(GalleryCulling.readFlag(path: plain.path) == .reject)
    }

    @Test func undoPutsBackTheRatingAndTellsThePreview() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png", in: root)
        GalleryCulling.writeRating(2, path: image.path)
        var rated = item(image)
        rated.rating = 2
        let manager = undoManager()

        manager.beginUndoGrouping()
        gallery.setRating(5, for: [rated], undoManager: manager)
        manager.endUndoGrouping()
        let revision = gallery.cullRevision
        manager.undo()

        #expect(GalleryCulling.readRating(path: image.path) == 2)
        #expect(gallery.cullRevision > revision)
    }

    /// Flagging a pick as a pick changes nothing, so there is nothing to undo.
    @Test func anUnchangedFlagRegistersNoUndo() throws {
        defer { try? fm.removeItem(at: root) }
        var picked = try item(write("a.png", in: root))
        picked.flag = .pick
        let manager = undoManager()

        manager.beginUndoGrouping()
        gallery.setFlag(.pick, for: [picked], undoManager: manager)
        gallery.setRating(0, for: [picked], undoManager: manager)
        manager.endUndoGrouping()

        #expect(manager.undoActionName.isEmpty)
    }
}
