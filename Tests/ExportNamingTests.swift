import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The names Export… gives its files: the prompt's first words and the date.
struct ExportNamingTests {
    private var date: Date {
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 11
        parts.hour = 10
        parts.minute = 15
        return Calendar.current.date(from: parts) ?? Date()
    }

    @Test func baseNameTakesThePromptsFirstWordsAndTheDate() {
        let name = ExportNaming.baseName(prompt: "red   fox\nin snow", date: date, fallback: "x")
        #expect(name == "red fox in snow – 2026-12-11 10.15")
    }

    /// Review Focus 1: unsafe characters go, Unicode stays.
    @Test func baseNameMakesUnsafeCharactersSafeAndKeepsUnicode() {
        let name = ExportNaming.baseName(prompt: "狐狸: a/b 🦊\u{7}", date: date, fallback: "x")
        #expect(!name.contains("/"))
        #expect(!name.contains(":"))
        #expect(name.contains("狐狸"))
        #expect(name.contains("🦊"))
        #expect(!name.unicodeScalars.contains { $0.value < 0x20 })
    }

    @Test func baseNameStopsAtSixtyCharactersOrEightWords() {
        let many = ExportNaming.baseName(prompt: "a b c d e f g h i j", date: date, fallback: "x")
        #expect(many.hasPrefix("a b c d e f g h – "))
        let long = String(repeating: "abcdefghi ", count: 10)
        let name = ExportNaming.baseName(prompt: long, date: date, fallback: "x")
        let head = name.components(separatedBy: " – ")[0]
        #expect(head.count <= 60)
        #expect(head == "abcdefghi abcdefghi abcdefghi abcdefghi abcdefghi abcdefghi")
    }

    @Test func baseNameFallsBackToTheFileName() {
        #expect(ExportNaming.baseName(prompt: nil, date: date, fallback: "img").hasPrefix("img – "))
        #expect(ExportNaming.baseName(prompt: " \n ", date: date, fallback: "img").hasPrefix("img – "))
    }

    /// Review Focus 3: no export overwrites a file, or another export.
    @Test func uniqueNamesNumberCollisionsAndAvoidExistingFiles() {
        let names = ExportNaming.uniqueNames(["a – d", "a – d"], ext: "png", existing: ["a – d.png"])
        #expect(names == ["a – d 2.png", "a – d 3.png"])
    }

    @Test func uniqueNamesLeaveDistinctNamesAlone() {
        #expect(ExportNaming.uniqueNames(["a", "b"], ext: "jpg", existing: ["a.png"]) == ["a.jpg", "b.jpg"])
    }

    @Test func aLeadingDotOrSpaceNeverMakesAHiddenFile() {
        let name = ExportNaming.baseName(prompt: "  ..hidden fox", date: date, fallback: "x")
        #expect(name.hasPrefix("hidden fox – "))
        #expect(ExportNaming.baseName(prompt: "...", date: date, fallback: "img").hasPrefix("img – "))
    }

    @Test func aFirstWordOverSixtyCharactersIsCutNotDropped() {
        let word = String(repeating: "x", count: 80)
        let name = ExportNaming.baseName(prompt: "\(word) fox", date: date, fallback: "img")
        #expect(name.hasPrefix(String(repeating: "x", count: 60) + " – "))
    }

    @Test func aFormatChangeSwapsOnlyAnImageExtension() {
        #expect(ExportNaming.name("fox.PNG", withExtension: "jpg") == "fox.jpg")
        #expect(ExportNaming.name("fox.jpeg", withExtension: "heic") == "fox.heic")
        #expect(ExportNaming.name("v1.2", withExtension: "jpg") == "v1.2.jpg")
        #expect(ExportNaming.name("fox", withExtension: "png") == "fox.png")
    }
}
