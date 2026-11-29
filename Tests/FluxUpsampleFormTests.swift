import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The FLUX panel's Upsample prompt toggle: a job carries it only when it runs as FLUX 3 on ComfyUI, the saved
/// form keeps it, and replaying an image restores it.
struct FluxUpsampleFormTests {
    private static func form(_ model: FluxModelVariant, upsample: Bool, onComfy: Bool) -> ParamsPanelState {
        let form = ParamsPanelState()
        form.model = model
        form.prompt = "a panda"
        form.upsamplePrompt = upsample
        form.routesToComfy = onComfy
        return form
    }

    @Test func makeJobUpsamplesOnlyFlux3OnComfy() {
        #expect(Self.form(.flux3Klein, upsample: true, onComfy: true).makeJob().upsamplePrompt)
        #expect(Self.form(.flux3KleinBase, upsample: true, onComfy: true).makeJob().upsamplePrompt)
        #expect(!Self.form(.flux3Klein, upsample: true, onComfy: false).makeJob().upsamplePrompt)
        #expect(!Self.form(.flux2Klein4B, upsample: true, onComfy: true).makeJob().upsamplePrompt)
        #expect(!Self.form(.flux3Klein, upsample: false, onComfy: true).makeJob().upsamplePrompt)
    }

    /// Without the upsampler's CLIP the toggle can be turned off but not on, so a saved "on" never strands a job
    /// that can only fail.
    @Test func theToggleCanAlwaysBeTurnedOff() {
        #expect(Self.form(.flux3Klein, upsample: true, onComfy: true).canToggleUpsample(upsamplerReady: false))
        #expect(!Self.form(.flux3Klein, upsample: false, onComfy: true).canToggleUpsample(upsamplerReady: false))
        #expect(Self.form(.flux3Klein, upsample: false, onComfy: true).canToggleUpsample(upsamplerReady: true))
        #expect(Self.form(.flux3Klein, upsample: true, onComfy: true).canToggleUpsample(upsamplerReady: true))
    }

    @Test func aCustomFlux3CheckpointUpsamplesOnComfy() {
        let form = Self.form(.custom, upsample: true, onComfy: true)
        form.customModelRepo = "me/tune"
        form.customBaseModel = .flux3KleinBase
        #expect(form.makeJob().upsamplePrompt)
    }

    @Test func replayRestoresUpsample() {
        let form = ParamsPanelState()
        form.apply(metadata: GenerationMetadata.from(job: FluxJob(model: .flux3Klein, upsamplePrompt: true)), newSeed: true)
        #expect(form.upsamplePrompt)
        form.apply(metadata: GenerationMetadata.from(job: FluxJob(model: .flux3Klein)), newSeed: true)
        #expect(!form.upsamplePrompt)
    }

    @Test func theSavedFormKeepsUpsample() throws {
        let form = Self.form(.flux3Klein, upsample: true, onComfy: true)
        #expect(form.snapshot().upsamplePrompt == true)
        let data = try JSONEncoder().encode(form.snapshot())
        #expect(try JSONDecoder().decode(FluxFormState.self, from: data).upsamplePrompt == true)
    }

    @Test func fluxFormStateDecodesWithoutUpsample() throws {
        let state = try JSONDecoder().decode(FluxFormState.self, from: Data(#"{"prompt": "p"}"#.utf8))
        #expect(state.prompt == "p")
        #expect(state.upsamplePrompt == nil)
    }
}
