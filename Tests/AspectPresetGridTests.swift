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
}
