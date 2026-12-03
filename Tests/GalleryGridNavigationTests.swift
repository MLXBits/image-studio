import CoreGraphics
import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Where ⇧ and an arrow move a range's end in the gallery grid (HIG-W6-02).
struct GalleryGridNavigationTests {
    private typealias Nav = GalleryGridNavigation

    /// Board 0: five cells, three to a row (a full row, then two). Board 1, below
    /// its own header: two cells.
    private let cells: [(path: IndexPath, frame: CGRect)] = {
        func cell(_ item: Int, _ section: Int, x: CGFloat, y: CGFloat) -> (path: IndexPath, frame: CGRect) {
            (IndexPath(item: item, section: section), CGRect(x: x, y: y, width: 60, height: 60))
        }
        return [
            cell(0, 0, x: 0, y: 30), cell(1, 0, x: 64, y: 30), cell(2, 0, x: 128, y: 30),
            cell(3, 0, x: 0, y: 94), cell(4, 0, x: 64, y: 94),
            cell(0, 1, x: 0, y: 190), cell(1, 1, x: 64, y: 190),
        ]
    }()

    @Test func leftAndRightStayInTheBoard() {
        #expect(Nav.neighbor(of: IndexPath(item: 1, section: 0), .right, cells: cells) == IndexPath(item: 2, section: 0))
        #expect(Nav.neighbor(of: IndexPath(item: 4, section: 0), .right, cells: cells) == nil)
        #expect(Nav.neighbor(of: IndexPath(item: 0, section: 1), .left, cells: cells) == nil)
    }

    @Test func downKeepsTheColumnAndCrossesBoards() {
        #expect(Nav.neighbor(of: IndexPath(item: 1, section: 0), .down, cells: cells) == IndexPath(item: 4, section: 0))
        #expect(Nav.neighbor(of: IndexPath(item: 4, section: 0), .down, cells: cells) == IndexPath(item: 1, section: 1))
    }

    /// The row below is shorter: the nearest cell in it, not nothing.
    @Test func downIntoAShortRowTakesTheNearestCell() {
        #expect(Nav.neighbor(of: IndexPath(item: 2, section: 0), .down, cells: cells) == IndexPath(item: 4, section: 0))
    }

    @Test func upMirrorsDownAndStopsAtTheTop() {
        #expect(Nav.neighbor(of: IndexPath(item: 0, section: 1), .up, cells: cells) == IndexPath(item: 3, section: 0))
        #expect(Nav.neighbor(of: IndexPath(item: 2, section: 0), .up, cells: cells) == nil)
    }
}
