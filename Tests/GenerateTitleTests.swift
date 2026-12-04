@testable import MLXBits_Image_Studio
import Testing

/// The Generate menu item and the toolbar's Generate read one rule for their title.
struct GenerateTitleTests {
    @Test func idleSaysGenerate() {
        #expect(GenerateTitle.current(isAnyRunning: false) == .generate)
    }

    @Test func runningSaysAddToQueue() {
        #expect(GenerateTitle.current(isAnyRunning: true) == .addToQueue)
    }
}
