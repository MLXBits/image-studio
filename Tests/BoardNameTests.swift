@testable import MLXBits_Image_Studio
import Testing

/// A folder name must stay one path component inside the library (HIG-W6-24).
struct BoardNameTests {
    @Test(arguments: ["Portraits", "2026-12 tests", "Café ☕", "  padded  ", "a.b", "2026:12", "", "   "])
    func acceptsOrdinaryNames(_ name: String) {
        #expect(BoardName.problem(name) == nil)
    }

    @Test(arguments: ["../x", "a/b", "/abs", "..", ".", ".hidden", "line\nbreak", "tab\there", "\t", " \t "])
    func rejectsNamesThatLeaveOneFolder(_ name: String) {
        #expect(BoardName.problem(name) != nil)
    }

    @Test func reservedIgnoresSurroundingSpaces() {
        #expect(BoardName.isReserved(" default "))
        #expect(!BoardName.isReserved("default x"))
    }

    @Test func defaultInAnyCaseIsTheLibraryRoot() {
        for name in ["", "   ", "Default", "default", "DEFAULT", "Default ", " default"] {
            #expect(BoardName.folderName(name) == nil)
        }
        #expect(BoardName.folderName("Portraits") == "Portraits")
    }

    @Test(arguments: ["Default", "default", "DEFAULT", "dEfAuLt"])
    func reservesDefaultInAnyCase(_ name: String) {
        #expect(BoardName.isReserved(name))
    }

    @Test(arguments: ["Defaults", "My Default", "Portraits", ""])
    func reservesOnlyTheExactName(_ name: String) {
        #expect(!BoardName.isReserved(name))
    }
}
