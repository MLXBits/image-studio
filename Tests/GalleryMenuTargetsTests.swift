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
