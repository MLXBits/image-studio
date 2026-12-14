import Foundation
@testable import MLXBits_Image_Studio
import Testing

struct SliderValueTests {
    @Test func committedClampsAndSnaps() {
        #expect(SliderValue.committed(20, range: 1 ... 15, step: 0.5, previous: 4) == 15)
        #expect(abs(SliderValue.committed(7.3, range: 1 ... 15, step: 0.5, previous: 4) - 7.5) < 1e-9)
        #expect(abs(SliderValue.committed(0.33, range: 0 ... 1, step: 0.05, previous: 0.5) - 0.35) < 1e-9)
        #expect(abs(SliderValue.committed(0.333, range: 0 ... 1, step: nil, previous: 0.5) - 0.333) < 1e-9)
    }

    @Test func emptyKeepsPrevious() {
        #expect(SliderValue.committed(nil, range: 1 ... 15, step: 0.5, previous: 4) == 4)
    }

    @Test func snappedValuesAreExactNotDrifted() {
        #expect(SliderValue.committed(0.33, range: 0 ... 1, step: 0.05, previous: 0.5) == 0.35)
        #expect(SliderValue.committed(0.71, range: 0 ... 1, step: 0.05, previous: 0.5) == 0.7)
        #expect(SliderValue.committed(7.3, range: 1 ... 15, step: 0.5, previous: 4) == 7.5)
    }

    @Test func belowTheLowerBoundClampsToIt() {
        #expect(SliderValue.committed(-3, range: 1 ... 15, step: 0.5, previous: 4) == 1)
    }

    @Test func nonFiniteKeepsPrevious() {
        #expect(SliderValue.committed(.nan, range: 1 ... 15, step: 0.5, previous: 4) == 4)
        #expect(SliderValue.committed(.infinity, range: 1 ... 15, step: 0.5, previous: 4) == 4)
        #expect(SliderValue.committed(-.infinity, range: 1 ... 15, step: nil, previous: 4) == 4)
    }

    @Test func stepNotDividingRangeSnapsFromLowerBoundThenClampsToUpper() {
        #expect(SliderValue.committed(0.95, range: 0 ... 1, step: 0.3, previous: 0.5) == 0.9)
        #expect(SliderValue.committed(1.0, range: 0 ... 1, step: 0.3, previous: 0.5) == 0.9)
    }
}
