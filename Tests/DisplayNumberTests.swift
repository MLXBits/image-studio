import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Every number a person reads, on screen or in copied metadata, follows the
/// locale; only CLI arguments and sidecars stay POSIX (AGENTS.md › Type).
struct DisplayNumberTests {
    @Test func followsTheLocale() {
        #expect(DisplayNumber.text(3.5, fractionDigits: 2, locale: Locale(identifier: "en_US")) == "3.50")
        #expect(DisplayNumber.text(3.5, fractionDigits: 2, locale: Locale(identifier: "de_DE")) == "3,50")
    }

    @Test func roundsToTheDigits() {
        #expect(DisplayNumber.text(0.256, fractionDigits: 1, locale: Locale(identifier: "en_US")) == "0.3")
        #expect(DisplayNumber.text(12, fractionDigits: 0, locale: Locale(identifier: "en_US")) == "12")
    }
}
