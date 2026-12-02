@testable import MLXBits_Image_Studio
import Testing

/// A folder name must stay one path component inside the library (HIG-W6-24).
struct BoardNameTests {
    @Test(arguments: ["Portraits", "2026-12 tests", "Café ☕", "  padded  ", "a.b", ""])
    func acceptsOrdinaryNames(_ name: String) {
        #expect(BoardName.problem(name) == nil)
    }

    @Test(arguments: ["../x", "a/b", "/abs", "..", ".", ".hidden", "a:b", "line\nbreak", "tab\there"])
    func rejectsNamesThatLeaveOneFolder(_ name: String) {
        #expect(BoardName.problem(name) != nil)
    }
}
