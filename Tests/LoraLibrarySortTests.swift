@testable import MLXBits_Image_Studio
import Testing

/// HIG-W6-23: the Settings LoRA library sorts by when it was added, name or rating.
struct LoraLibrarySortTests {
    private func entry(_ name: String, _ rating: LoraRating = .unrated) -> LibraryLora {
        var entry = LibraryLora(name: name, path: "/loras/\(name).safetensors")
        entry.rating = rating
        return entry
    }

    @Test func addedKeepsInsertionOrder() {
        let entries = [entry("b"), entry("a"), entry("c")]
        #expect(LoraLibrarySort.sorted(entries, by: .added).map(\.name) == ["b", "a", "c"])
    }

    @Test func nameUsesLocalizedStandard() {
        let entries = [entry("style10"), entry("Style2"), entry("anime")]
        #expect(LoraLibrarySort.sorted(entries, by: .name).map(\.name) == ["anime", "Style2", "style10"])
    }

    @Test func ratingGroupsStable() {
        let entries = [entry("u1"), entry("n1", .nsfw), entry("s1", .sfw), entry("u2"), entry("s2", .sfw)]
        #expect(LoraLibrarySort.sorted(entries, by: .rating).map(\.name) == ["s1", "s2", "n1", "u1", "u2"])
    }
}
