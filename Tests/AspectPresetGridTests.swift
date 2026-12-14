@testable import MLXBits_Image_Studio
import SwiftUI
import Testing

struct AspectPresetGridTests {
    @Test func freeStartsAtSquare() {
        for d in [MoveCommandDirection.left, .right, .up, .down] {
            #expect(AspectPresetGrid.neighbor(of: .free, d) == .sq1h1)
        }
    }

    @Test func rightFromSquareIsTopOfFirstPair() {
        #expect(AspectPresetGrid.neighbor(of: .sq1h1, .right) == .w5h4)
    }

    @Test func leftFromEitherRowReachesSquare() {
        #expect(AspectPresetGrid.neighbor(of: .w5h4, .left) == .sq1h1)
        #expect(AspectPresetGrid.neighbor(of: .w4h5, .left) == .sq1h1)
    }

    @Test func horizontalKeepsTheRow() {
        #expect(AspectPresetGrid.neighbor(of: .w3h2, .right) == .w16h9)
        #expect(AspectPresetGrid.neighbor(of: .w2h3, .right) == .w9h16)
    }

    @Test func verticalSwapsWithinPair() {
        #expect(AspectPresetGrid.neighbor(of: .w16h9, .down) == .w9h16)
        #expect(AspectPresetGrid.neighbor(of: .w9h16, .up) == .w16h9)
    }

    @Test func edgesStop() {
        #expect(AspectPresetGrid.neighbor(of: .w21h9, .right) == nil)
        #expect(AspectPresetGrid.neighbor(of: .sq1h1, .left) == nil)
        #expect(AspectPresetGrid.neighbor(of: .sq1h1, .up) == nil)
        #expect(AspectPresetGrid.neighbor(of: .w5h4, .up) == nil)
    }

    @Test func bottomRowMovesAcrossColumns() {
        #expect(AspectPresetGrid.neighbor(of: .w2h3, .left) == .w4h5)
        #expect(AspectPresetGrid.neighbor(of: .w3h4, .right) == .w9h21)
    }

    /// At a small target with a 32px step, 5:4 snaps to 416×320, which on its own reads as 4:3.
    @Test func snappedPresetKeepsItsSelection() {
        let (w, h) = AspectPreset.w5h4.dimensions(megapixels: 0.13, constraints: .flux2) ?? (0, 0)
        #expect(AspectPreset.detect(w: w, h: h) == .w4h3)
        #expect(AspectPreset.resynced(selected: .w5h4, w: w, h: h) == .w5h4)
    }

    /// Two Right presses from 1:1 reach 3:2, even where 5:4's snapped size reads as 4:3.
    @Test func arrowWalkSurvivesSnapping() {
        let first = AspectPresetGrid.neighbor(of: .sq1h1, .right) ?? .free
        let (w, h) = first.dimensions(megapixels: 0.13, constraints: .flux2) ?? (0, 0)
        let shown = AspectPreset.resynced(selected: first, w: w, h: h)
        #expect(AspectPresetGrid.neighbor(of: shown, .right) == .w3h2)
    }

    @Test func externalSizeChangeStillReclassifies() {
        #expect(AspectPreset.resynced(selected: .w5h4, w: 1024, h: 1024) == .sq1h1)
        #expect(AspectPreset.resynced(selected: .w16h9, w: 416, h: 320) == .w4h3)
        #expect(AspectPreset.resynced(selected: .w5h4, w: 1000, h: 200) == .free)
    }
}
