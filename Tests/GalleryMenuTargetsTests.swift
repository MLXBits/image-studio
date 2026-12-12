import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Which images the image menus and the New Folder dialog act on.
struct GalleryMenuTargetsTests {
    private let shown = UUID()
    private let other = UUID()

    /// Ruling 13: the detail pane acts on the image it shows, whatever is selected.
    @Test func theDetailPaneActsOnItsOwnImageOnly() {
        #expect(!GalleryMenuScope.item.takesSelection(shown, selection: [shown, other]))
        #expect(!GalleryMenuScope.item.takesSelection(shown, selection: [shown]))
    }

    @Test func theGridTakesTheSelectionOnlyWhenTheImageIsInIt() {
        #expect(GalleryMenuScope.selection.takesSelection(shown, selection: [shown, other]))
        #expect(!GalleryMenuScope.selection.takesSelection(shown, selection: [other]))
    }

    /// Ruling 14: New Folder… from empty space or the Default header makes an
    /// empty folder, whatever is selected.
    @Test func newFolderFromEmptySpaceMovesNothing() {
        #expect(NewFolderTarget.empty.imagesToMove(selection: [shown, other]).isEmpty)
    }

    @Test func newFolderFromTheSelectionMovesTheSelection() {
        #expect(NewFolderTarget.selection.imagesToMove(selection: [shown, other]) == [shown, other])
        #expect(NewFolderTarget.selection.imagesToMove(selection: []).isEmpty)
    }

    @Test func newFolderFromTheDetailPaneMovesItsImage() {
        #expect(NewFolderTarget.images([shown]).imagesToMove(selection: [shown, other]) == [shown])
    }
}

/// Which image Compare pairs with the one it opens on.
struct GalleryCompareTests {
    private static func item(_ name: String, board: String = "Default") -> GalleryItem {
        GalleryItem(
            id: UUID(), path: "/out/\(board)/\(name).png", board: board, modifiedAt: Date(timeIntervalSince1970: 0),
            searchHaystack: name
        )
    }

    private let alone = item("alone")
    private let first = item("first", board: "Pets")
    private let second = item("second", board: "Pets")
    private let third = item("third", board: "Pets")

    private var shown: [GalleryItem] {
        [alone, first, second, third]
    }

    @Test func twoSelectedInDifferentFoldersCompareEachOther() {
        let selection: Set = [alone.id, third.id]
        #expect(GalleryCompare.candidate(for: alone, selection: selection, scope: .selection, shown: shown) == third)
        #expect(GalleryCompare.candidate(for: third, selection: selection, scope: .selection, shown: shown) == alone)
    }

    @Test func anImageOutsideTheSelectionComparesWithItsNeighbour() {
        let selection: Set = [alone.id, third.id]
        #expect(GalleryCompare.candidate(for: first, selection: selection, scope: .selection, shown: shown) == second)
    }

    @Test func theDetailPaneComparesWithTheNeighbourWhateverIsSelected() {
        let selection: Set = [first.id, third.id]
        #expect(GalleryCompare.candidate(for: first, selection: selection, scope: .item, shown: shown) == second)
    }

    @Test func oneSelectedTakesTheNextThenThePreviousNeighbour() {
        #expect(GalleryCompare.candidate(for: first, selection: [first.id], scope: .selection, shown: shown) == second)
        #expect(GalleryCompare.candidate(for: third, selection: [third.id], scope: .selection, shown: shown) == second)
    }

    @Test func anImageAloneInItsFolderHasNothingToCompare() {
        #expect(GalleryCompare.candidate(for: alone, selection: [alone.id], scope: .selection, shown: shown) == nil)
    }
}
