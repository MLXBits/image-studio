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

    @Test func fullListAcceptsInternalDrag() {
        pasteboard.clearContents()
        pasteboard.setString("token", forType: OutgoingImages.privatePathType)
        #expect(DropAcceptance.accepts(pasteboard, acceptsNew: false))
        pasteboard.releaseGlobally()
    }
}
