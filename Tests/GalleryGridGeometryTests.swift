import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// HIG-W6-19: thumbnail size steps, and the inserts and deletes the grid animates.
struct GalleryGridGeometryTests {
    /// Grid widths across the gallery pane's range and a little past each end.
    private static let gridWidths = stride(from: 100.0, through: 520.0, by: 1.0)

    private let a = UUID(), b = UUID(), c = UUID(), n = UUID()

    private func columns(_ size: Double, _ width: Double) -> Int {
        GalleryThumbnailSize.columns(gridWidth: width, size: size)
    }

    /// Fixed sizes gave a 300-point grid 4, 2, 2, 1 and 1 columns, so two of the
    /// four presses changed nothing.
    @Test func everyZoomInDropsOneColumn() {
        for width in Self.gridWidths {
            var size = GalleryThumbnailSize.smallest
            while let next = GalleryThumbnailSize.larger(than: size, gridWidth: width) {
                #expect(columns(next, width) == columns(size, width) - 1, "grid \(width), size \(size)")
                size = next
            }
            #expect(columns(size, width) == 1, "grid \(width)")
        }
    }

    @Test func everyZoomOutAddsOneColumn() {
        for width in Self.gridWidths {
            var size = 10000.0
            while let next = GalleryThumbnailSize.smaller(than: size, gridWidth: width) {
                #expect(columns(next, width) == columns(size, width) + 1, "grid \(width), size \(size)")
                #expect(next >= GalleryThumbnailSize.smallest, "grid \(width)")
                size = next
            }
            #expect(columns(size, width) == columns(GalleryThumbnailSize.smallest, width), "grid \(width)")
        }
    }

    @Test func aThreeHundredPointGridStepsThroughEveryColumnCount() {
        var counts = [columns(GalleryThumbnailSize.smallest, 300)]
        var size = GalleryThumbnailSize.smallest
        while let next = GalleryThumbnailSize.larger(than: size, gridWidth: 300) {
            size = next
            counts.append(columns(size, 300))
        }
        #expect(counts == [4, 3, 2, 1])
    }

    @Test func zoomStopsAtEachEnd() {
        #expect(GalleryThumbnailSize.larger(than: 10000, gridWidth: 300) == nil)
        #expect(GalleryThumbnailSize.smaller(than: GalleryThumbnailSize.smallest, gridWidth: 300) == nil)
        // Before the grid has a width, neither step can change it.
        #expect(GalleryThumbnailSize.larger(than: GalleryThumbnailSize.smallest, gridWidth: 0) == nil)
        #expect(GalleryThumbnailSize.smaller(than: GalleryThumbnailSize.smallest, gridWidth: 0) == nil)
    }

    /// An older build's stored size, between column counts, still moves one column.
    @Test func aStoredSizeOffTheColumnsStepsOneColumn() throws {
        let next = try #require(GalleryThumbnailSize.larger(than: 96, gridWidth: 300))
        #expect(columns(next, 300) == columns(96, 300) - 1)
    }

    @Test func cellsFillTheRow() {
        for width in Self.gridWidths {
            let size = GalleryThumbnailSize.smallest
            let cols = Double(columns(size, width))
            let used = cols * GalleryThumbnailSize.cellWidth(gridWidth: width, size: size)
                + (cols - 1) * GalleryThumbnailSize.spacing
            let available = width - GalleryThumbnailSize.leadingInset - GalleryThumbnailSize.trailingInset
            #expect(used <= available && available - used < cols, "grid \(width)")
        }
    }

    /// The flags change on the main queue, after the update; two widths before it
    /// runs must leave them matching the second, not the first.
    @Test func zoomFlagsFollowTheLatestWidth() async {
        let zoom = GalleryGridZoom()
        zoom.update(gridWidth: 300, size: GalleryThumbnailSize.smallest)
        zoom.update(gridWidth: 100, size: GalleryThumbnailSize.smallest)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(!zoom.canZoomIn)
        #expect(!zoom.canZoomOut)
    }

    @Test func clearingTheGridTurnsBothStepsOff() async {
        let zoom = GalleryGridZoom()
        zoom.update(gridWidth: 600, size: 120)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(zoom.canZoomIn)
        #expect(zoom.canZoomOut)
        zoom.clear()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(!zoom.canZoomIn)
        #expect(!zoom.canZoomOut)
        zoom.update(gridWidth: 600, size: 120)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(zoom.canZoomIn)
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
