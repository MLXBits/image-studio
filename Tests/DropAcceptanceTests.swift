import AppKit
@testable import MLXBits_Image_Studio
import Testing

/// HIG-W6-10: a well highlights only for a drag it can take. Each test uses a
/// pasteboard of its own, never the drag or general one.
@MainActor
struct DropAcceptanceTests {
    private let pasteboard = NSPasteboard(name: .init("DropAcceptanceTests-\(UUID().uuidString)"))

    private func fileURLs(_ names: [String]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(names.map { URL(fileURLWithPath: "/tmp/\($0)") as NSURL })
    }

    @Test func imageFileURLAccepted() {
        fileURLs(["a.png"])
        #expect(DropAcceptance.accepts(pasteboard, acceptsNew: true))
        pasteboard.releaseGlobally()
    }

    @Test func textFileURLRefused() {
        fileURLs(["a.txt"])
        #expect(!DropAcceptance.accepts(pasteboard, acceptsNew: true))
        pasteboard.releaseGlobally()
    }

    @Test func mixedFileURLsAccepted() {
        fileURLs(["a.txt", "b.heic"])
        #expect(DropAcceptance.accepts(pasteboard, acceptsNew: true))
        pasteboard.releaseGlobally()
    }

    @Test func imageDataAccepted() {
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50]), forType: .png)
        #expect(DropAcceptance.accepts(pasteboard, acceptsNew: true))
        pasteboard.releaseGlobally()
    }

    @Test func plainTextRefused() {
        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)
        #expect(!DropAcceptance.accepts(pasteboard, acceptsNew: true))
        pasteboard.releaseGlobally()
    }

    @Test func fullListRefusesNewImage() {
        fileURLs(["a.png"])
        #expect(!DropAcceptance.accepts(pasteboard, acceptsNew: false))
        pasteboard.releaseGlobally()
    }

    /// A row's own drag (a reorder) still lands on a full list.
    @Test func fullListAcceptsInternalDrag() {
        pasteboard.clearContents()
        pasteboard.setString(OutgoingImages.dragToken(for: "/lib/a.png"), forType: OutgoingImages.privatePathType)
        #expect(DropAcceptance.accepts(pasteboard, acceptsNew: false) { $0 == "/lib/a.png" })
        pasteboard.releaseGlobally()
    }

    /// A gallery image dragged onto a full list is a new image: no highlight.
    @Test func fullListRefusesNewInternalDrag() {
        pasteboard.clearContents()
        pasteboard.setString(OutgoingImages.dragToken(for: "/out/new.png"), forType: OutgoingImages.privatePathType)
        #expect(!DropAcceptance.accepts(pasteboard, acceptsNew: false) { $0 == "/lib/a.png" })
        pasteboard.releaseGlobally()
    }

    /// A drop takes the originals, in drag order. The clean copy on each item's file
    /// URL is a new file every drag, so a list could not tell it already held one.
    @Test func ownDragGivesTheOriginalsInOrder() {
        pasteboard.clearContents()
        let items = ["/lib/b.png", "/lib/a.png"].map { path in
            let item = NSPasteboardItem()
            item.setString(OutgoingImages.dragToken(for: path), forType: OutgoingImages.privatePathType)
            item.setString(URL(fileURLWithPath: "/cache/\(UUID().uuidString)/x.png").absoluteString, forType: .fileURL)
            return item
        }
        pasteboard.writeObjects(items)
        #expect(DropAcceptance.ownDragPaths(pasteboard) == ["/lib/b.png", "/lib/a.png"])
        pasteboard.releaseGlobally()
    }

    /// A token the table has forgotten keeps its place, through its file URL.
    @Test func ownDragFallsBackToTheFileURLForAForgottenToken() {
        pasteboard.clearContents()
        let known = NSPasteboardItem()
        known.setString(OutgoingImages.dragToken(for: "/lib/a.png"), forType: OutgoingImages.privatePathType)
        known.setString(URL(fileURLWithPath: "/cache/1/a.png").absoluteString, forType: .fileURL)
        let forgotten = NSPasteboardItem()
        forgotten.setString("forgotten-token", forType: OutgoingImages.privatePathType)
        forgotten.setString(URL(fileURLWithPath: "/cache/2/b.png").absoluteString, forType: .fileURL)
        pasteboard.writeObjects([forgotten, known])
        #expect(DropAcceptance.ownDragPaths(pasteboard) == ["/cache/2/b.png", "/lib/a.png"])
        pasteboard.releaseGlobally()
    }

    /// Another app's drag, or a token from an earlier run, isn't the app's own drag.
    @Test func otherDragsGiveNoOwnPaths() {
        fileURLs(["a.png"])
        #expect(DropAcceptance.ownDragPaths(pasteboard).isEmpty)
        pasteboard.clearContents()
        pasteboard.setString("not-a-token", forType: OutgoingImages.privatePathType)
        #expect(DropAcceptance.ownDragPaths(pasteboard).isEmpty)
        pasteboard.releaseGlobally()
    }
}
