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
        #expect(PreviewRestore.outcome(stored: "/a.png", scannedPaths: ["/a.png"], libraryAvailable: true) == .select("/a.png"))
    }

    @Test func anUnlistedPathIsDropped() {
        #expect(PreviewRestore.outcome(stored: "/gone.png", scannedPaths: ["/a.png"], libraryAvailable: true) == .drop)
    }

    @Test func nothingStoredRestoresNothing() {
        #expect(PreviewRestore.outcome(stored: nil, scannedPaths: ["/a.png"], libraryAvailable: true) == .none)
    }

    /// A library on a drive that isn't connected scans as empty: the image waits for it.
    @Test func anUnavailableLibraryKeepsThePath() {
        #expect(PreviewRestore.outcome(stored: "/Volumes/Art/a.png", scannedPaths: [], libraryAvailable: false) == .keep)
    }
}
