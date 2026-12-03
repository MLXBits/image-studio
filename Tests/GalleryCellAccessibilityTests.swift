@testable import MLXBits_Image_Studio
import Testing

/// What VoiceOver says for a gallery cell (HIG-W7-04).
struct GalleryCellAccessibilityTests {
    @Test func readsTheDescriptionThenTheFlagAndRating() {
        #expect(GalleryCellAccessibility.label(description: "a fox", flag: .pick, rating: 3) == "a fox, Picked, 3 stars")
        #expect(GalleryCellAccessibility.label(description: "a fox", flag: .reject, rating: 1) == "a fox, Rejected, 1 star")
    }

    @Test func anUnculledImageIsJustItsDescription() {
        #expect(GalleryCellAccessibility.label(description: "a fox", flag: nil, rating: 0) == "a fox")
    }
}
