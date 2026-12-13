import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// HIG-W6-19: thumbnail size steps, and the inserts and deletes the grid animates.
struct GalleryGridGeometryTests {
    private let a = UUID(), b = UUID(), c = UUID(), n = UUID()

    @Test func largerSteps() {
        #expect(GalleryThumbnailSize.larger(than: 64) == 96)
        #expect(GalleryThumbnailSize.larger(than: 192) == 256)
        #expect(GalleryThumbnailSize.larger(than: 256) == 256)
        #expect(GalleryThumbnailSize.larger(than: 100) == 128)
    }

    @Test func smallerSteps() {
        #expect(GalleryThumbnailSize.smaller(than: 96) == 64)
        #expect(GalleryThumbnailSize.smaller(than: 64) == 64)
        #expect(GalleryThumbnailSize.smaller(than: 100) == 64)
    }

    @Test func insertAtFront() throws {
        let diff = try #require(GalleryGridDiff.changes(from: [("A", [a, b])], to: [("A", [n, a, b])]))
        #expect(diff.inserts == [IndexPath(item: 0, section: 0)])
        #expect(diff.deletes.isEmpty)
    }

    @Test func deleteInMiddle() throws {
        let diff = try #require(GalleryGridDiff.changes(from: [("A", [a, b, c])], to: [("A", [a, c])]))
        #expect(diff.deletes == [IndexPath(item: 1, section: 0)])
        #expect(diff.inserts.isEmpty)
    }

    @Test func insertAndDeleteAcrossSections() throws {
        let diff = try #require(GalleryGridDiff.changes(
            from: [("A", [a, b]), ("B", [c])], to: [("A", [a]), ("B", [n, c])]
        ))
        #expect(diff.deletes == [IndexPath(item: 1, section: 0)])
        #expect(diff.inserts == [IndexPath(item: 0, section: 1)])
    }

    @Test func boardChangeGivesNil() {
        #expect(GalleryGridDiff.changes(from: [("A", [a])], to: [("B", [a])]) == nil)
    }

    @Test func reorderGivesNil() {
        #expect(GalleryGridDiff.changes(from: [("A", [a, b])], to: [("A", [b, a])]) == nil)
    }

    /// A filter, search or model switch swaps most of the grid: that reloads.
    @Test func largeChangeGivesNil() {
        let old = (0 ..< 40).map { _ in UUID() }
        let new = (0 ..< 40).map { _ in UUID() }
        #expect(GalleryGridDiff.changes(from: [("A", old)], to: [("A", new)]) == nil)
    }

    @Test func unchangedSectionsGiveEmptyDiff() throws {
        let diff = try #require(GalleryGridDiff.changes(from: [("A", [a, b])], to: [("A", [a, b])]))
        #expect(diff.inserts.isEmpty && diff.deletes.isEmpty)
    }
}
