@testable import MLXBits_Image_Studio
import Testing

/// The family's label in the UI is apart from its raw value, which is on disk (LoRA libraries, settings keys).
@Suite("Model family display names")
struct ModelFamilyDisplayNameTests {
    /// One FLUX family runs FLUX.2 and FLUX 3, so its label names neither.
    @Test func fluxShowsAsFlux() {
        #expect(ModelFamily.flux.displayName == "FLUX")
        #expect(ModelFamily.flux.rawValue == "FLUX.2")
        #expect(ModelFamily.flux.id == "flux.2")
    }

    @Test(arguments: [ModelFamily.ideogram4, .krea2, .zimage, .qwen21, .seedvr2])
    func otherFamiliesShowTheirRawValue(family: ModelFamily) {
        #expect(family.displayName == family.rawValue)
    }

    @Test func aFluxNotificationNamesFlux() {
        let text = BackgroundSignals.content(for: JobFinish(family: .flux, outcome: .completed(images: 1)))
        #expect(text.title == "FLUX finished")
    }
}
