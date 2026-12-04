import CoreGraphics
@testable import MLXBits_Image_Studio
import Testing

/// The gallery's saved width changes only on the user's move. A mouse drag of the
/// divider is caught by its mouse-down; an assistive move (VoiceOver, Switch Control)
/// by a resize notification that no layout explains.
struct SplitViewHookTests {
    @Test func theDividerSitsTheGalleryWidthFromTheEnd() {
        #expect(SplitWidth.dividerPosition(splitWidth: 1000, galleryWidth: 260, dividerThickness: 1) == 739)
    }

    @Test func anAssistiveMoveIsSaved() {
        #expect(SplitWidth.isAssistiveMove(
            assistiveTechRunning: true, previousSplitWidth: 1000, splitWidth: 1000.2,
            layoutUnderWay: false
        ))
    }

    @Test func withoutAssistiveTechOnlyTheMouseSaves() {
        #expect(!SplitWidth.isAssistiveMove(
            assistiveTechRunning: false, previousSplitWidth: 1000, splitWidth: 1000,
            layoutUnderWay: false
        ))
    }

    /// A window resize or a params toggle posts the new width, then a same-width
    /// notification as the panes settle.
    @Test func aResizeIsNotAMove() {
        #expect(!SplitWidth.isAssistiveMove(
            assistiveTechRunning: true, previousSplitWidth: 1000, splitWidth: 649,
            layoutUnderWay: false
        ))
        #expect(!SplitWidth.isAssistiveMove(
            assistiveTechRunning: true, previousSplitWidth: 649, splitWidth: 649,
            layoutUnderWay: true
        ))
    }

    /// The queue's animation moves the divider at a fixed split width, in live resize.
    @Test func anAnimationIsNotAnAssistiveMove() {
        #expect(!SplitWidth.isAssistiveMove(
            assistiveTechRunning: true, previousSplitWidth: 841, splitWidth: 841,
            layoutUnderWay: true
        ))
    }

    @Test func theHooksOwnChangesAreNotSaved() {
        #expect(!SplitWidth.isAssistiveMove(
            assistiveTechRunning: true, previousSplitWidth: 1000, splitWidth: 1000,
            layoutUnderWay: true
        ))
        #expect(!SplitWidth.isAssistiveMove(
            assistiveTechRunning: true, previousSplitWidth: nil, splitWidth: 1000,
            layoutUnderWay: false
        ))
    }

    @Test func aSavedWidthStaysInTheGalleryRange() {
        #expect(SplitWidth.savable(90) == 160)
        #expect(SplitWidth.savable(700) == 500)
        #expect(SplitWidth.savable(312) == 312)
    }
}
