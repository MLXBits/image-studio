@testable import MLXBits_Image_Studio
import Testing

struct HexColorTests {
    @Test func acceptsSixDigitsAnyCase() {
        #expect(HexColor.normalized("1a2b3c") == "#1A2B3C")
        #expect(HexColor.normalized(" #1A2B3C ") == "#1A2B3C")
    }

    @Test func rejectsEverythingElse() {
        for bad in ["", "12345", "1234567", "GGGGGG", "#12 345", "##123456"] {
            #expect(HexColor.normalized(bad) == nil)
        }
    }
}
