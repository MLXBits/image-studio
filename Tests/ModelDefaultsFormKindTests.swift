@testable import MLXBits_Image_Studio
import Testing

/// Settings → Models picks each row's form by family, in one exhaustive switch,
/// so a new family can't fall through to Flux's form unnoticed.
@MainActor
struct ModelDefaultsFormKindTests {
    private typealias Kind = ModelDefaultsView.FormKind

    @Test func eachModelShowsItsFamilysForm() {
        #expect(Kind(.model(.flux3Klein)) == .fluxComfy(.flux3Klein))
        #expect(Kind(.model(.flux3KleinBase)) == .fluxComfy(.flux3KleinBase))
        #expect(Kind(.model(.ideogram4)) == .ideogram4)
        #expect(Kind(.model(.krea2)) == .krea2)
        #expect(Kind(.model(.zimageTurbo)) == .zimage(.zimageTurbo))
        #expect(Kind(.model(.zimage)) == .zimage(.zimage))
        #expect(Kind(.model(.qwen21Turbo)) == .qwen21)
        #expect(Kind(.seedVR2) == .seedVR2)
        #expect(Kind(.kandinsky) == .kandinsky)
    }

    /// FLUX.2 and FLUX 3 run on ComfyUI too, so they get the form with the server's file pickers.
    @Test func fluxShowsTheComfyForm() {
        for model in FluxModelVariant.builtIn + [.flux3Klein, .flux3KleinBase] {
            #expect(Kind(.model(model)) == .fluxComfy(model))
        }
        #expect(Kind(.model(.custom)) == .flux(.custom))
    }

    /// The footer spaces its own sentences, so a caller's extra sentence never runs into the next.
    @Test func theComfyFooterSpacesItsSentences() {
        #expect(ModelDefaultsView.comfyFilesFooterText().contains("files. Local mflux"))
        #expect(ModelDefaultsView.comfyFilesFooterText("The CLIP loads on demand.")
            .contains("files. The CLIP loads on demand. Local mflux"))
    }

    /// The forms with ComfyUI pickers ask the server for its files when they open.
    @Test func onlyTheComfyFormsDiscoverServerFiles() {
        #expect(Kind(.model(.flux2Klein9B)).discoversServerFiles)
        #expect(Kind(.model(.krea2)).discoversServerFiles)
        #expect(Kind(.model(.qwen21Turbo)).discoversServerFiles)
        #expect(Kind(.seedVR2).discoversServerFiles)
        #expect(Kind(.kandinsky).discoversServerFiles)
        #expect(Kind(.model(.flux3Klein)).discoversServerFiles)
        #expect(!Kind(.model(.custom)).discoversServerFiles)
        #expect(!Kind(.model(.ideogram4)).discoversServerFiles)
        #expect(!Kind(.model(.zimage)).discoversServerFiles)
    }

    /// The FLUX backend is one family toggle, but each variant routes on its own files: a variant with no
    /// server files still runs locally, so its form keeps the mflux rows (Low RAM lives only there).
    @Test func aFluxVariantWithoutServerFilesKeepsItsLocalRows() {
        let settings = AppSettings()
        settings.suspendPersistence()
        settings.comfyURL = "http://comfy-host:8188"
        settings.comfyBackendEnabled = [ModelFamily.flux.id: true]
        settings.comfyUNet = [FluxModelVariant.flux2Klein4B.rawValue: "unet.safetensors"]
        settings.comfyClip = [FluxModelVariant.flux2Klein4B.rawValue: "clip.safetensors"]
        settings.comfyVae = [FluxModelVariant.flux2Klein4B.rawValue: "vae.safetensors"]
        #expect(!ModelDefaultsView.showsMfluxRows(.flux2Klein4B, settings: settings))
        #expect(ModelDefaultsView.showsMfluxRows(.flux3Klein, settings: settings))
        #expect(ModelDefaultsView.showsMfluxRows(.flux2Klein9B, settings: settings))
        settings.comfyBackendEnabled = [ModelFamily.flux.id: false]
        #expect(ModelDefaultsView.showsMfluxRows(.flux2Klein4B, settings: settings))
    }
}
