@testable import MLXBits_Image_Studio
import Testing

/// What VoiceOver says for a generated image (HIG-W7-03).
struct ImageDescriptionTests {
    private static func info(prompt: String, model: String = "FLUX.2 Klein", width: Int = 768, height: Int = 512)
        -> ImageMetadataInfo {
        var info = ImageMetadataInfo(path: "/a.png")
        info.prompt = prompt
        info.modelName = model
        info.width = width
        info.height = height
        return info
    }

    @Test func readsThePromptThenTheModelAndSize() {
        #expect(Self.info(prompt: "  a red fox in snow\n").imageDescription
            == "a red fox in snow, FLUX.2 Klein, 768 by 512 pixels")
    }

    @Test func aLongPromptStopsAtAWordWithAnEllipsis() {
        // Seven characters a word: the cut falls mid-word, so it backs up to a break.
        let prompt = String(repeating: "rabbit ", count: 40) + "end"
        let spoken = Self.info(prompt: prompt).imageDescription
        let head = spoken.components(separatedBy: "…")[0]
        #expect(head.count <= ImageMetadataInfo.describedPromptLength)
        #expect(head.hasSuffix("rabbit"))
        #expect(spoken.hasSuffix("…, FLUX.2 Klein, 768 by 512 pixels"))
    }

    @Test func shortenedDropsATrailingCommaAndKeepsALeadingBracket() {
        #expect(ImageMetadataInfo.shortened("(cat), sitting on a mat", to: 8) == "(cat)…")
        #expect(ImageMetadataInfo.shortened("short", to: 8) == "short")
    }

    @Test func anImageWithoutASidecarIsStillNamed() {
        #expect(ImageMetadataInfo(path: "/a.png").imageDescription == "Image")
        #expect(Self.info(prompt: "", width: 0, height: 0).imageDescription == "FLUX.2 Klein")
    }
}
