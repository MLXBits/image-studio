@testable import MLXBits_Image_Studio
import Testing

@MainActor
struct PromptStylingTests {
    private let golden = PromptTemplate(
        name: "Golden", positiveTemplate: "{prompt}, golden hour", negativeTemplate: "blurry", category: .custom
    )
    private let wrap = PromptTemplate(
        name: "Wrap", positiveTemplate: "photo of {prompt}, sharp", category: .custom
    )

    @Test func appendsPositiveAndNegativeWhenSent() {
        let out = PromptStyling.apply([golden], prompt: "a cat", negative: "ugly", sendsNegativePrompt: true)
        #expect(out.positive == "a cat, golden hour")
        #expect(out.negative == "ugly, blurry")
    }

    @Test func dropsTemplateNegativeWhenFamilySendsNone() {
        let out = PromptStyling.apply([golden], prompt: "a cat", negative: "", sendsNegativePrompt: false)
        #expect(out.negative.isEmpty)
    }

    @Test func noTemplatesLeavesPromptsAlone() {
        let out = PromptStyling.apply([], prompt: "a cat", negative: "x", sendsNegativePrompt: true)
        #expect(out.positive == "a cat" && out.negative == "x")
    }

    @Test func fansOutAfterTemplating() {
        let jobs = PromptFanOut.jobs(prompt: "a {red|blue} car", scenarioPrompts: nil, count: 1) {
            PromptStyling.apply([golden], prompt: $0, negative: "", sendsNegativePrompt: false)
        }
        // The expander shuffles option coverage, so compare as a set.
        #expect(jobs.map(\.positive).sorted() == ["a blue car, golden hour", "a red car, golden hour"])
    }

    @Test func ghostIsTheAddedSuffix() {
        #expect(PromptStyling.positiveGhost([golden], prompt: "a cat") == ", golden hour")
        #expect(PromptStyling.positiveGhost([], prompt: "a cat").isEmpty)
    }

    @Test func ghostIsEmptyWhenTemplateWrapsThePrompt() {
        #expect(PromptStyling.positiveGhost([wrap], prompt: "a cat").isEmpty)
    }

    @Test func negativeGhostNeedsAFamilyThatSendsOne() {
        #expect(PromptStyling.negativeGhost([golden], negative: "", sendsNegativePrompt: true) == "blurry")
        #expect(PromptStyling.negativeGhost([golden], negative: "", sendsNegativePrompt: false).isEmpty)
    }

    @Test func formsDecideWhetherTheyNeedANegativePrompt() {
        let krea = Krea2ParamsPanelState()
        krea.guidance = 1.0
        #expect(!krea.sendsNegativePrompt)
        krea.guidance = 3.0
        #expect(krea.sendsNegativePrompt)
        let zimage = ZImageParamsPanelState()
        zimage.variant = .zimageTurbo
        #expect(!zimage.sendsNegativePrompt)
    }
}
