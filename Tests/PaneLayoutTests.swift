import CoreGraphics
@testable import MLXBits_Image_Studio
import Testing

/// The main window's pane row: params 350 + 1, the preview from 320 (160 on a tight
/// screen with the queue open), the gallery from 160, the queue inspector from 300.
struct PaneLayoutTests {
    @Test func theWindowMinimumIsAHalfScreenTile() {
        #expect(PaneLayout.windowMinWidth == 700)
    }

    @Test func paramsNeedTheFullRow() {
        #expect(PaneLayout.minRowWidth(params: true, queueOpen: false, screenWidth: 1512) == 832)
    }

    @Test func onATightScreenThePreviewYieldsForTheQueue() {
        #expect(PaneLayout.previewMinWidth(params: true, queueOpen: true, screenWidth: 1024) == 212)
        #expect(PaneLayout.minRowWidth(params: true, queueOpen: true, screenWidth: 1024) == 724)
    }

    @Test func thePreviewNeverYieldsPastItsFloor() {
        #expect(PaneLayout.previewMinWidth(params: true, queueOpen: true, screenWidth: 900) == 160)
    }

    @Test func thePreviewKeepsItsMinimumWithoutTheQueueOrParams() {
        #expect(PaneLayout.previewMinWidth(params: true, queueOpen: false, screenWidth: 1024) == 320)
        #expect(PaneLayout.previewMinWidth(params: false, queueOpen: true, screenWidth: 1024) == 320)
        #expect(PaneLayout.previewMinWidth(params: true, queueOpen: true, screenWidth: nil) == 320)
    }

    @Test func paramsShowFromTheThreshold() {
        #expect(!PaneLayout.paramsVisible(preference: true, rowWidth: 831, queueOpen: false, screenWidth: 1512))
        #expect(PaneLayout.paramsVisible(preference: true, rowWidth: 831.5, queueOpen: false, screenWidth: 1512))
        #expect(!PaneLayout.paramsVisible(preference: false, rowWidth: 2000, queueOpen: false, screenWidth: 1512))
        #expect(PaneLayout.paramsVisible(preference: true, rowWidth: 0, queueOpen: false, screenWidth: nil))
    }

    @Test func theQueueKeepsParamsOnATightScreen() {
        #expect(PaneLayout.paramsVisible(preference: true, rowWidth: 724, queueOpen: true, screenWidth: 1024))
    }

    @Test func onlyAnOpenQueueHoldsTheRowWideEnoughForParams() {
        #expect(PaneLayout.rowFrameMinWidth(paramsVisible: true, queueOpen: true, screenWidth: 1512) == 832)
        #expect(PaneLayout.rowFrameMinWidth(paramsVisible: true, queueOpen: false, screenWidth: 1512) == 481)
        #expect(PaneLayout.rowFrameMinWidth(paramsVisible: false, queueOpen: true, screenWidth: 1512) == 481)
    }

    @Test func showingParamsGrowsByTheShortfall() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let frame = CGRect(x: 100, y: 0, width: 600, height: 800)
        #expect(
            PaneLayout.frameToShowParams(windowFrame: frame, rowWidth: 600, queueOpen: false, visibleFrame: visible)
                == CGRect(x: 100, y: 0, width: 832, height: 800)
        )
    }

    @Test func showingParamsAtTheRightEdgeGrowsLeftward() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let frame = CGRect(x: 1000, y: 0, width: 512, height: 800)
        let grown = PaneLayout.frameToShowParams(
            windowFrame: frame, rowWidth: 512, queueOpen: false, visibleFrame: visible
        )
        #expect(grown?.maxX == 1512)
        #expect(grown?.width == 832)
    }

    @Test func showingParamsLeavesAWideEnoughWindowAlone() {
        let frame = CGRect(x: 0, y: 0, width: 1400, height: 900)
        #expect(
            PaneLayout.frameToShowParams(
                windowFrame: frame, rowWidth: 1400, queueOpen: false,
                visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 900)
            ) == frame
        )
    }

    @Test func showingParamsIsImpossibleOnAScreenTooNarrow() {
        #expect(
            PaneLayout.frameToShowParams(
                windowFrame: CGRect(x: 0, y: 0, width: 600, height: 600), rowWidth: 600,
                queueOpen: false, visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 600)
            ) == nil
        )
    }

    /// AppKit makes room for the queue at its ideal width, so on a tight screen the ideal
    /// is what's left beside the row, down to the queue's minimum.
    @Test func onATightScreenTheQueueOpensNoWiderThanTheRoomLeft() {
        #expect(PaneLayout.inspectorIdealWidth(params: true, screenWidth: 1024) == 300)
        #expect(PaneLayout.inspectorIdealWidth(params: true, screenWidth: 1180) == 348)
        #expect(PaneLayout.inspectorIdealWidth(params: true, screenWidth: 1512) == 360)
        #expect(PaneLayout.inspectorIdealWidth(params: false, screenWidth: 1024) == 360)
        #expect(PaneLayout.inspectorIdealWidth(params: true, screenWidth: nil) == 360)
    }

    /// The queue grew the window rightward, past the screen's edge: it moves back by
    /// what it grew, no more.
    @Test func aWindowTheQueueGrewPastTheEdgeMovesBack() {
        let visible = CGRect(x: 0, y: 74, width: 1352, height: 774)
        let before = CGRect(x: 452, y: 311, width: 900, height: 300)
        let grown = CGRect(x: 452, y: 311, width: 1260, height: 300)
        #expect(
            PaneLayout.frameAfterGrowth(grown, from: before, visibleFrame: visible)
                == CGRect(x: 92, y: 311, width: 1260, height: 300)
        )
    }

    /// A window the user left partly off screen stays as far off as it was.
    @Test func aParkedWindowKeepsItsOverhang() {
        let visible = CGRect(x: 0, y: 74, width: 1352, height: 774)
        let before = CGRect(x: 600, y: 311, width: 900, height: 300)
        let grown = CGRect(x: 600, y: 311, width: 1260, height: 300)
        #expect(PaneLayout.frameAfterGrowth(grown, from: before, visibleFrame: visible).maxX == 1500)
        #expect(PaneLayout.frameAfterGrowth(before, from: before, visibleFrame: visible) == before)
    }

    @Test func aWindowPastTheRightEdgeIsShiftedBackOnScreen() {
        let visible = CGRect(x: 0, y: 74, width: 1352, height: 774)
        let frame = CGRect(x: 452, y: 311, width: 1260, height: 300)
        #expect(
            PaneLayout.frameOnScreen(frame, visibleFrame: visible)
                == CGRect(x: 92, y: 311, width: 1260, height: 300)
        )
    }

    @Test func aWindowOnScreenStaysPut() {
        let visible = CGRect(x: 0, y: 74, width: 1352, height: 774)
        let frame = CGRect(x: 100, y: 311, width: 1192, height: 300)
        #expect(PaneLayout.frameOnScreen(frame, visibleFrame: visible) == frame)
    }
}
