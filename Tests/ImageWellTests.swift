@testable import MLXBits_Image_Studio
import Testing

/// The preview's prev/next arrows sit inside the image well, clear of its edge,
/// never straddling it (hand check, 2026-12-19).
struct ImageWellTests {
    @Test func arrowsSitInsideTheWell() {
        #expect(ImageWell.inset == 16)
        #expect(ImageWell.navInset >= ImageWell.inset + 8)
    }
}
