import Foundation
@testable import MLXBits_Image_Studio
import Testing

struct GalleryRangeSelectionTests {
    /// The range follows the visible grid, so an image in a collapsed or filtered
    /// board (absent from `order`) is never selected (HIG-W6-01).
    @Test func rangeCoversOnlyVisibleItemsBetweenAnchorAndTarget() {
        let a = UUID(), b = UUID(), c = UUID(), hidden = UUID()
        let range = GalleryRangeSelection.extend(
            selection: [a], anchorId: a, targetId: c, order: [a, b, c], previous: nil
        )
        #expect(range?.result == [a, b, c])
        #expect(range?.result.contains(hidden) == false)
    }

    /// ⇧ and an arrow move the range's far end, so the range remembers it.
    @Test func rangeRemembersItsFarEnd() {
        let a = UUID(), b = UUID(), c = UUID()
        let range = GalleryRangeSelection.extend(
            selection: [a], anchorId: a, targetId: c, order: [a, b, c], previous: nil
        )
        #expect(range?.targetId == c)
    }

    @Test func rangeWorksBackwards() {
        let a = UUID(), b = UUID(), c = UUID()
        let range = GalleryRangeSelection.extend(
            selection: [c], anchorId: c, targetId: a, order: [a, b, c], previous: nil
        )
        #expect(range?.result == [a, b, c])
    }

    /// A second ⇧-click from the same anchor replaces the first range, as in Finder.
    @Test func secondShiftClickFromSameAnchorReplacesTheRange() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let order = [a, b, c, d]
        let first = GalleryRangeSelection.extend(
            selection: [a], anchorId: a, targetId: d, order: order, previous: nil
        )
        let second = GalleryRangeSelection.extend(
            selection: first?.result ?? [], anchorId: a, targetId: b, order: order, previous: first
        )
        #expect(second?.result == [a, b])
    }

    /// Items selected before the range survive a later, shorter range.
    @Test func earlierSelectionOutsideTheRangeIsKept() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let order = [a, b, c, d, e]
        let first = GalleryRangeSelection.extend(
            selection: [e, b], anchorId: b, targetId: d, order: order, previous: nil
        )
        #expect(first?.result == [e, b, c, d])
        let second = GalleryRangeSelection.extend(
            selection: first?.result ?? [], anchorId: b, targetId: c, order: order, previous: first
        )
        #expect(second?.result == [e, b, c])
    }

    /// A ⌘-click after the range makes the clicked image the anchor and forgets
    /// the range (the gallery clears it), so the next range builds on what is
    /// selected now.
    @Test func rangeAfterCommandClickBuildsOnTheCurrentSelection() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let order = [a, b, c, d, e]
        let first = GalleryRangeSelection.extend(
            selection: [a], anchorId: a, targetId: b, order: order, previous: nil
        )
        var afterCommandClick = first?.result ?? []
        afterCommandClick.insert(e)
        let second = GalleryRangeSelection.extend(
            selection: afterCommandClick, anchorId: e, targetId: d, order: order, previous: nil
        )
        #expect(second?.result == [a, b, d, e])
    }

    /// The selection changed since the last range (it no longer equals the
    /// range's result), so that range's base is not reused.
    @Test func changedSelectionIsTheNewBase() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let order = [a, b, c, d]
        let first = GalleryRangeSelection.extend(
            selection: [a], anchorId: a, targetId: c, order: order, previous: nil
        )
        var changed = first?.result ?? []
        changed.insert(d)
        let second = GalleryRangeSelection.extend(
            selection: changed, anchorId: a, targetId: b, order: order, previous: first
        )
        #expect(second?.result == [a, b, c, d])
    }

    @Test func anchorOrTargetNotVisibleGivesNil() {
        let a = UUID(), b = UUID(), gone = UUID()
        #expect(GalleryRangeSelection.extend(
            selection: [gone], anchorId: gone, targetId: b, order: [a, b], previous: nil
        ) == nil)
        #expect(GalleryRangeSelection.extend(
            selection: [a], anchorId: a, targetId: gone, order: [a, b], previous: nil
        ) == nil)
    }
}
