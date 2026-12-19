@testable import MLXBits_Image_Studio
import SwiftUI
import Testing

/// ← and → step through images in reading order, so they swap under a
/// right-to-left layout (HIG-W8-19).
struct ArrowStepTests {
    @Test func leftToRight() {
        #expect(ArrowStep.step(keyCode: 123, layoutDirection: .leftToRight) == -1)
        #expect(ArrowStep.step(keyCode: 124, layoutDirection: .leftToRight) == 1)
    }

    @Test func rightToLeftFlips() {
        #expect(ArrowStep.step(keyCode: 123, layoutDirection: .rightToLeft) == 1)
        #expect(ArrowStep.step(keyCode: 124, layoutDirection: .rightToLeft) == -1)
    }

    @Test func otherKeysAreNil() {
        #expect(ArrowStep.step(keyCode: 126, layoutDirection: .leftToRight) == nil)
    }
}
