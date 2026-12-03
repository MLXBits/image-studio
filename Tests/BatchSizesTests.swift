@testable import MLXBits_Image_Studio
import Testing

/// Generate ▸ Generate Batch offers the batch button's sizes.
struct BatchSizesTests {
    @Test func presetSizesAreTheThreeFixedOnes() {
        #expect(BatchSizes.counts(preset: 5, custom: 7) == [3, 5, 10])
    }

    @Test func aCustomSizeComesLast() {
        #expect(BatchSizes.counts(preset: 0, custom: 7) == [3, 5, 10, 7])
    }

    @Test func aCustomSizeEqualToAFixedOneIsNotRepeated() {
        #expect(BatchSizes.counts(preset: 0, custom: 5) == [3, 5, 10])
    }
}
