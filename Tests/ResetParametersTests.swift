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

    /// A Flux form on `model`, as a launch on it leaves the form.
    private func fluxForm(on model: FluxModelVariant, settings s: AppSettings) -> ParamsPanelState {
        s.lastModel = model
        let form = ParamsPanelState()
        form.applyDefaults(settings: s, library: LoraLibraryStore())
        return form
    }

    /// Each Flux model keeps its own steps and guidance, across switches and launches.
    @Test func eachFluxModelKeepsItsOwnTuning() {
        let s = settings()
        let form = fluxForm(on: .flux2KleinBase9B, settings: s)
        form.steps = 28
        form.guidance = 3.0
        form.model = .flux2Klein4B
        form.retune(settings: s)
        #expect(form.steps == FluxModelVariant.flux2Klein4B.defaultSteps)
        form.steps = 6
        s.lastForms.flux = form.snapshot()

        let relaunched = fluxForm(on: .flux2Klein4B, settings: s)
        #expect(relaunched.steps == 6)
        relaunched.model = .flux2KleinBase9B
        relaunched.retune(settings: s)
        #expect(relaunched.steps == 28)
        #expect(relaunched.guidance == 3.0)
    }

    /// A reset is the model's pair from then on: switching away and back keeps it.
    @Test func aResetSticksAcrossASwitch() throws {
        let s = settings()
        let forms = FamilyForms()
        forms.flux.applyDefaults(settings: s, library: LoraLibraryStore())
        forms.flux.model = .flux2KleinBase9B
        forms.flux.retune(settings: s)
        forms.flux.steps = 28
        s.lastForms.flux = forms.flux.snapshot()
        try #require(forms.resetActiveToModelDefaults(settings: s) != nil)
        forms.flux.model = .flux2Klein4B
        forms.flux.retune(settings: s)
        forms.flux.model = .flux2KleinBase9B
        forms.flux.retune(settings: s)
        #expect(forms.flux.steps == FluxModelVariant.flux2KleinBase9B.defaultSteps)
    }

    /// A switch to a custom checkpoint takes its target's pair, and files the outgoing one
    /// under the model it was set on.
    @Test func aCustomCheckpointTakesItsTargetsTuning() {
        let s = settings()
        let form = fluxForm(on: .flux2Klein4B, settings: s)
        form.customBaseModel = .flux2KleinBase9B
        form.model = .custom
        form.retune(settings: s)
        #expect(form.steps == FluxModelVariant.flux2KleinBase9B.defaultSteps)
        let saved = form.snapshot().tuning ?? [:]
        #expect(saved[FluxModelVariant.flux2Klein4B.rawValue]?.steps == FluxModelVariant.flux2Klein4B.defaultSteps)
        #expect(saved[FluxModelVariant.flux2KleinBase9B.rawValue]?.steps == FluxModelVariant.flux2KleinBase9B.defaultSteps)
    }

    /// Undo moves the picker back under the guard, with no retune, then writes the values:
    /// they land on the restored model, and the outgoing pair stays on its own.
    @Test func valuesWrittenAfterAGuardedMoveLandOnTheRestoredModel() {
        let s = settings()
        let form = fluxForm(on: .flux2Klein4B, settings: s)
        form.model = .flux2KleinBase9B
        form.startingValues = ModelStartingValues(steps: 28, guidance: 3.0, quantize: 8, width: 1024, height: 1024)
        let saved = form.snapshot().tuning ?? [:]
        #expect(saved[FluxModelVariant.flux2Klein4B.rawValue]?.steps == FluxModelVariant.flux2Klein4B.defaultSteps)
        #expect(saved[FluxModelVariant.flux2KleinBase9B.rawValue]?.steps == 28)
        #expect(form.tuningModel == .flux2KleinBase9B)
    }

    /// Locate… in Settings moves a library path; every form's LoRA follows it.
    @Test func formsFollowALoraTheLibraryMoved() {
        let entry = LibraryLora(name: "k", path: "/old/k.safetensors", modelFamily: .krea2)
        var moved = entry
        moved.path = "/new/k.safetensors"
        let paths = LoraLibraryStore.movedPaths(from: [entry], to: [moved])
        #expect(paths == ["/old/k.safetensors": "/new/k.safetensors"])
        let forms = FamilyForms()
        forms.krea2.loras = [LoraEntry(path: "/old/k.safetensors", modelFamily: .krea2)]
        forms.followMovedLoras(paths)
        #expect(forms.krea2.loras.first?.path == "/new/k.safetensors")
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
