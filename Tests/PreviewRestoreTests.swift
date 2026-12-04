import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Each profile gets its previewed image back after a relaunch or a profile switch,
/// once its gallery has scanned; an image no longer there is forgotten.
struct PreviewRestoreTests {
    @Test func eachProfileHasItsOwnPreviewKey() {
        #expect(PreviewRestore.key(profileID: UUID()) != PreviewRestore.key(profileID: UUID()))
    }

    @Test func aListedPathIsSelected() {
        #expect(PreviewRestore.outcome(stored: "/a.png", scannedPaths: ["/a.png"]) == .select("/a.png"))
    }

    @Test func anUnlistedPathIsDropped() {
        #expect(PreviewRestore.outcome(stored: "/gone.png", scannedPaths: ["/a.png"]) == .drop)
    }

    @Test func nothingStoredRestoresNothing() {
        #expect(PreviewRestore.outcome(stored: nil, scannedPaths: ["/a.png"]) == .none)
    }
}
