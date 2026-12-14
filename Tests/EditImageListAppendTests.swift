@testable import MLXBits_Image_Studio
import Testing

struct EditImageListAppendTests {
    @Test func skipsDuplicatesByAdoptedPath() {
        var paths = ["/lib/a.png"]
        EditImageListView
            .appendAdopted(["/x/a.png", "/x/b.png"], to: &paths, maxCount: nil) { "/lib/" + String($0.split(separator: "/").last ?? "") }
        #expect(paths == ["/lib/a.png", "/lib/b.png"])
    }

    /// Use as Edit Reference on a selection: every image, in order, once.
    @Test func addsASelectionOnceEach() {
        var paths = ["/lib/b.png"]
        EditImageListView.appendAdopted(
            ["/lib/a.png", "/lib/b.png", "/lib/c.png"], to: &paths, maxCount: nil
        ) { $0 }
        #expect(paths == ["/lib/b.png", "/lib/a.png", "/lib/c.png"])
    }

    @Test func capChecksBeforeAdopting() {
        var paths = ["/a"]
        var adoptCalls = 0
        EditImageListView.appendAdopted(["/b", "/c", "/d"], to: &paths, maxCount: 2) { adoptCalls += 1; return $0 }
        #expect(paths == ["/a", "/b"])
        #expect(adoptCalls == 1)
    }

    @Test func fullListNeverAdopts() {
        var paths = ["/a"]
        var adoptCalls = 0
        EditImageListView.appendAdopted(["/b"], to: &paths, maxCount: 1) { adoptCalls += 1; return $0 }
        #expect(paths == ["/a"])
        #expect(adoptCalls == 0)
    }

    @Test func appendReportsOverflow() {
        var paths = ["a"]
        let left = EditImageListView.appendAdopted(["b", "c", "d"], to: &paths, maxCount: 2) { $0 }
        #expect(paths == ["a", "b"])
        #expect(left == 2)
    }

    /// Use as Reference on an image already listed leaves it where it is.
    @Test func appendLeavesListedImageInPlace() {
        var paths = ["a", "b", "c"]
        let left = EditImageListView.appendAdopted(["a"], to: &paths, maxCount: 3) { $0 }
        #expect(paths == ["a", "b", "c"])
        #expect(left == 0)
    }

    @Test func placeMovesExisting() {
        var paths = ["a", "b", "c"]
        let left = EditImageListView.place(["c"], at: 0, in: &paths, maxCount: nil) { "A-" + $0 }
        #expect(paths == ["c", "a", "b"])
        #expect(left == 0)
    }

    /// The insert index counts before the move, like `Array.move(fromOffsets:toOffset:)`.
    @Test func placeMovesExistingEvenWhenFull() {
        var paths = ["a", "b", "c"]
        let left = EditImageListView.place(["a"], at: 2, in: &paths, maxCount: 3) { "A-" + $0 }
        #expect(paths == ["b", "a", "c"])
        #expect(left == 0)
    }

    @Test func placeInsertsNewAtIndex() {
        var paths = ["a", "b"]
        EditImageListView.place(["x"], at: 1, in: &paths, maxCount: nil) { "A-" + $0 }
        #expect(paths == ["a", "A-x", "b"])
    }

    @Test func placeStopsAtCap() {
        var paths = ["a", "b"]
        let left = EditImageListView.place(["x", "y"], at: 0, in: &paths, maxCount: 3) { "A-" + $0 }
        #expect(paths == ["A-x", "a", "b"])
        #expect(left == 1)
    }

    @Test func overflowNoteCountsWhatTheListGained() throws {
        let note = try #require(EditReferenceOverflow(before: ["a"], after: ["a", "b", "c"], offered: 5, leftOut: 2))
        #expect(note.added == 2)
        #expect(note.offered == 5)
        #expect(note.paths == ["a", "b", "c"])
    }

    @Test func noOverflowNoteWhenNothingWasLeftOut() {
        #expect(EditReferenceOverflow(before: [], after: ["a"], offered: 1, leftOut: 0) == nil)
    }
}
