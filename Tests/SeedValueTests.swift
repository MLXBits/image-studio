@testable import MLXBits_Image_Studio
import Testing

struct SeedValueTests {
    @Test func randomShowsEmpty() {
        #expect(SeedValue.shown(-1) == nil)
    }

    @Test func zeroIsAFixedSeed() {
        #expect(SeedValue.shown(0) == 0)
        #expect(SeedValue.stored(0) == 0)
    }

    @Test func typedMinusOneIsRandom() {
        #expect(SeedValue.stored(-1) == SeedValue.random)
        #expect(SeedValue.shown(SeedValue.stored(-1)) == nil)
    }

    @Test func negativeMeansRandom() {
        #expect(SeedValue.stored(-5) == -1)
        #expect(SeedValue.stored(nil) == -1)
    }

    @Test func typedSeedIsKept() {
        #expect(SeedValue.stored(482_913_377) == 482_913_377)
    }

    @Test func rollIsInRange() {
        for _ in 0 ..< 100 {
            #expect(SeedValue.rollRange.contains(SeedValue.rolled()))
        }
    }

    @Test func isRandomMatchesStored() {
        #expect(SeedValue.isRandom(-1))
        #expect(SeedValue.isRandom(-5))
        #expect(!SeedValue.isRandom(0))
        #expect(!SeedValue.isRandom(42))
    }

    @Test func percentDropsFloatingPointDrift() {
        #expect(Percent.rounded(0.55 * 100) == 55)
        #expect(Percent.rounded(0.6 * 100) == 60)
        #expect(Percent.rounded(0.05 * 100) == 5)
        #expect((0.55 * 20).rounded() / 20 == 0.55)
    }
}
