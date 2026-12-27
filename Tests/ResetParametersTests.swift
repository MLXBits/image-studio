@testable import MLXBits_Image_Studio
import Testing

/// Generate ▸ Reset Parameters to Model Defaults (HIG-W9-01): the model's built-in
/// steps, guidance, precision and size, and nothing that is the user's work.
@MainActor
struct ResetParametersTests {
    private func settings() -> AppSettings {
        let settings = AppSettings(stored: AppSettings.Stored())
        settings.suspendPersistence()
        return settings
    }

    /// A new form's size is the aspect presets' target at 1:1, not a fixed 1024.
    @Test func startingSizeFollowsTheMegapixelTarget() {
        let s = settings()
        s.targetMegapixels = 2.0
        let d = s.resolvedDefaults(for: .krea2)
        let expected = FluxModelVariant.krea2.dimensionConstraints.dimensions(ratio: 1, megapixels: 2.0)
        #expect(d.width == expected.width)
        #expect(d.height == expected.height)
        #expect(d.steps == FluxModelVariant.krea2.defaultSteps)
        #expect(d.quantize == FluxModelVariant.krea2.recommendedQuantize)
    }

    @Test func resetPutsTheStartingValuesBackAndKeepsTheRest() throws {
        let s = settings()
        let forms = FamilyForms()
        forms.flux.model = .krea2
        let krea = forms.krea2
        krea.prompt = "a lighthouse"
        krea.seed = 42
        krea.loras = [LoraEntry(path: "/loras/k.safetensors", modelFamily: .krea2)]
        krea.steps = 3
        krea.guidance = 4.5
        krea.quantize = 4
        krea.width = 640
        krea.height = 480
        #expect(forms.activeDiffersFromModelDefaults(settings: s))

        let before = try #require(forms.resetActiveToModelDefaults(settings: s))
        #expect(before.steps == 3)
        #expect(before.width == 640)
        let d = s.resolvedDefaults(for: .krea2)
        #expect(krea.steps == d.steps)
        #expect(krea.guidance == d.guidance)
        #expect(krea.quantize == d.quantize)
        #expect(krea.width == d.width)
        #expect(krea.height == d.height)
        #expect(krea.prompt == "a lighthouse")
        #expect(krea.seed == 42)
        #expect(krea.loras.count == 1)
        #expect(!forms.activeDiffersFromModelDefaults(settings: s))
        #expect(forms.resetActiveToModelDefaults(settings: s) == nil)
    }

    /// Undo writes the replaced values back through the same property.
    @Test func theReplacedValuesRestoreTheForm() throws {
        let s = settings()
        let forms = FamilyForms()
        forms.flux.model = .flux2Klein4B
        forms.flux.steps = 11
        forms.flux.width = 768
        let before = try #require(forms.resetActiveToModelDefaults(settings: s))
        forms.flux.startingValues = before
        #expect(forms.flux.steps == 11)
        #expect(forms.flux.width == 768)
    }

    @Test func ideogramResetsItsPresetAndHasNoStepsOrGuidance() {
        let s = settings()
        let start = Ideogram4ParamsPanelState.modelStartingValues(settings: s)
        #expect(start.preset == .normal)
        #expect(start.steps == nil)
        #expect(start.guidance == nil)
        #expect(start.quantize == 8)
    }

    @Test func qwenHasNoGuidance() {
        let s = settings()
        #expect(Qwen21ParamsPanelState().modelStartingValues(settings: s).guidance == nil)
        #expect(Qwen21ParamsPanelState().startingValues.guidance == nil)
    }

    /// A custom checkpoint starts from the model it loads as.
    @Test func aCustomCheckpointUsesTheModelItLoadsAs() {
        let s = settings()
        let flux = ParamsPanelState()
        flux.model = .custom
        flux.customBaseModel = .flux2KleinBase9B
        #expect(flux.modelStartingValues(settings: s) == ModelStartingValues(s.resolvedDefaults(for: .flux2KleinBase9B)))
    }

    /// Flux keeps its last steps and guidance across launches, for the model they were set on.
    @Test func fluxRestoresStepsAndGuidanceOnlyForTheirModel() {
        let s = settings()
        let used = ParamsPanelState()
        used.model = .flux2KleinBase9B
        used.steps = 28
        used.guidance = 3.0
        s.lastForms.flux = used.snapshot()
        s.lastModel = .flux2KleinBase9B

        let restored = ParamsPanelState()
        restored.applyDefaults(settings: s, library: LoraLibraryStore())
        #expect(restored.steps == 28)
        #expect(restored.guidance == 3.0)

        s.lastModel = .flux2Klein4B
        let other = ParamsPanelState()
        other.applyDefaults(settings: s, library: LoraLibraryStore())
        let d = s.resolvedDefaults(for: .flux2Klein4B)
        #expect(other.steps == d.steps)
        #expect(other.guidance == d.guidance)
    }

    /// At launch a custom checkpoint starts where the reset would put it.
    @Test func aCustomCheckpointLaunchesOnTheModelItLoadsAs() {
        let s = settings()
        s.lastModel = .custom
        s.lastCustomBaseModel = .flux2Klein9B
        let forms = FamilyForms()
        forms.flux.applyDefaults(settings: s, library: LoraLibraryStore())
        #expect(forms.flux.steps == FluxModelVariant.flux2Klein9B.defaultSteps)
        #expect(!forms.activeDiffersFromModelDefaults(settings: s))
    }
}
