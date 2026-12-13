import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// What the gallery says when it leaves images alone (a toast) or fails (an
/// alert that doesn't repeat its title and keeps paths out of the text).
@MainActor
struct GalleryMessagesTests {
    private let root: URL
    private let fm = FileManager.default
    private let gallery = GalleryStore()

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("GalleryMessages-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        gallery.activate(thumbnailDirectory: root.appendingPathComponent(".thumbs"))
    }

    private func write(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    @Test func removeFailureAlertsNameTheActionNotStripping() {
        let failed = GalleryMessages.stripFailed([URL(fileURLWithPath: "/tmp/a.png")])
        #expect(failed.title == "Couldn't Remove Prompt and Settings")
        #expect(!failed.message.localizedCaseInsensitiveContains("strip"))
        let undone = GalleryMessages.unstripFailed(["a.png"])
        #expect(!undone.message.localizedCaseInsensitiveContains("strip"))
    }

    @Test func aRemoveFailureWhoseOriginalIsOnlyInTheTrashSaysSo() {
        let kept = URL(fileURLWithPath: "/tmp/a.png")
        let stranded = URL(fileURLWithPath: "/tmp/b.png")
        let both = GalleryMessages.stripFailed([kept, stranded], inTrash: [stranded])
        let paragraphs = both.message.components(separatedBy: "\n\n")
        #expect(paragraphs.count == 2)
        #expect(paragraphs[0].contains("a.png") && !paragraphs[0].contains("b.png"))
        #expect(paragraphs[1].contains("b.png") && paragraphs[1].contains("Trash"))
        let only = GalleryMessages.stripFailed([stranded], inTrash: [stranded])
        #expect(!only.message.contains("still has"))
    }

    /// Another file is at the path: it may or may not be the image, so the alert
    /// says neither that it still has its settings nor that it is in the Trash.
    @Test func aRemoveFailureWithAnotherFileInPlaceMakesNoClaim() {
        let replaced = URL(fileURLWithPath: "/tmp/c.png")
        let alert = GalleryMessages.stripFailed([replaced], replaced: [replaced])
        #expect(alert.message.contains("c.png"))
        #expect(!alert.message.contains("still has"))
        #expect(!alert.message.contains("Trash"))
    }

    @Test func anExportFailureCountsTheImages() {
        let one = GalleryMessages.exportFailed([URL(fileURLWithPath: "/tmp/a.png")])
        #expect(one.title.contains("1"))
        let two = GalleryMessages.exportFailed(["a", "b"].map { URL(fileURLWithPath: "/tmp/\($0).png") })
        #expect(two.title.contains("2"))
        #expect(!two.message.contains("/tmp"))
    }

    /// Copy says so when it copied fewer images than asked; copying them all says nothing.
    @Test func aCopyThatLeavesImagesOutSaysHowMany() throws {
        #expect(GalleryMessages.copyFailed(asked: 3, copied: 3) == nil)
        let none = try #require(GalleryMessages.copyFailed(asked: 3, copied: 0))
        #expect(none.title.contains("3"))
        // The pasteboard may have been cleared before it refused: claim nothing about it.
        #expect(none.message.contains("Nothing was copied"))
        #expect(!none.message.contains("still holds"))
        let some = try #require(GalleryMessages.copyFailed(asked: 3, copied: 2))
        #expect(some.title.contains("1"))
        #expect(some.message.contains("2"))
        #expect(!some.message.contains("Nothing"))
    }

    /// Refusing to write over the image being exported has its own message,
    /// not the folder-permissions one.
    @Test func anExportOverItsSourceSaysWhy() throws {
        let url = URL(fileURLWithPath: "/tmp/a.png")
        #expect(GalleryMessages.exportAlert(for: .done) == nil)
        let refused = try #require(GalleryMessages.exportAlert(for: .overSource(url)))
        #expect(refused.message.contains("can't replace"))
        #expect(!refused.message.contains("write to the folder"))
        let failed = try #require(GalleryMessages.exportAlert(for: .failed([url])))
        #expect(failed == GalleryMessages.exportFailed([url]))
    }

    @Test func aBatchThatKeepsNothingSaysNothing() {
        #expect(GalleryMessages.kept(inDropArea: 0, picks: 0) == nil)
    }

    @Test func aBatchNamesBothKindsItKept() throws {
        let kept = try #require(GalleryMessages.kept(inDropArea: 2, picks: 3))
        #expect(kept.contains("2"))
        #expect(kept.contains("3"))
        #expect(kept.contains("first"))
    }

    @Test func aBatchDeleteThatSkipsSourcesAndPicksIsARefusalNotAnAlert() throws {
        defer { try? fm.removeItem(at: root) }
        let source = try write("a.png")
        let pick = try write("b.png")
        GalleryCulling.writeFlag(.pick, path: pick.path)
        gallery.lockedPaths = [source.path]
        let items = [source, pick].map {
            GalleryItem(id: UUID(), path: $0.path, board: "Default", modifiedAt: Date(), searchHaystack: "")
        }

        #expect(gallery.deleteItems(items, outputDir: root.path).isEmpty)
        #expect(gallery.alert == nil)
        #expect(gallery.refusal == GalleryMessages.kept(inDropArea: 1, picks: 1))
    }

    @Test func aFailedMoveKeepsThePathOutOfTheMessage() throws {
        defer { try? fm.removeItem(at: root) }
        let image = try write("a.png")
        let board = root.appendingPathComponent("Board")
        try fm.createDirectory(at: board, withIntermediateDirectories: true)
        try Data("y".utf8).write(to: board.appendingPathComponent("a.png"))
        let item = GalleryItem(id: UUID(), path: image.path, board: "Default", modifiedAt: Date(), searchHaystack: "")

        #expect(gallery.moveItems([item], toBoard: "Board", outputDir: root.path).isEmpty)
        let alert = try #require(gallery.alert)
        #expect(!alert.message.contains(root.path))
        #expect(!alert.message.contains(alert.title))
        #expect(alert.files == [image])
    }

    @Test func aBatchMoveGivesEveryReasonAndListsOnlyWhatStayed() {
        let a = root.appendingPathComponent("a.png")
        let b = root.appendingPathComponent("b.png")
        let alert = GalleryMessages.moveFailed([
            (a, GalleryMoveError.nameTaken("a.png")),
            (b, GalleryMoveError.sidecarLeftBehind("b.png")),
        ])
        #expect(alert.message.contains(GalleryMoveError.nameTaken("a.png").localizedDescription))
        #expect(alert.message.contains(GalleryMoveError.sidecarLeftBehind("b.png").localizedDescription))
        #expect(alert.message.contains("a.png is still in its folder."))
        #expect(!alert.message.contains("b.png is still"))
        #expect(alert.files == [a, b])
    }

    @Test func aRenameToDefaultSaysWhatToDo() {
        #expect(!gallery.renameBoard("Board", to: "Default", outputDir: root.path))
        #expect(gallery.alert?.message == GalleryMessages.renameToDefault)
    }

    @Test func aRenameToDefaultInAnyCaseIsRefused() {
        for name in ["default", "DEFAULT"] {
            #expect(!gallery.renameBoard("Board", to: name, outputDir: root.path))
            #expect(gallery.alert?.message == GalleryMessages.renameToDefault)
        }
    }
}
