import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Krea 2 and Z-Image share one form core: the same prompt, size, img2img and
/// PiD fields, saved, restored and replayed by one implementation, so a field
/// added to one family's form can't be lost by the other's save.
@MainActor
struct PromptImageFormTests {
    private let library = LoraLibraryStore()

    private func filled<Form: PromptImageForm>(_ form: Form) -> Form {
        var f = form
        f.prompt = "a fox"
        f.negativePrompt = "blur"
        f.width = 832
        f.height = 1216
        f.steps = 12
        f.guidance = 2.5
        f.quantize = 4
        f.loras = [LoraEntry(path: "/loras/a.safetensors", modelFamily: .krea2)]
        f.imagePath = "/out/a.png"
        f.imageStrength = 0.4
        f.board = "Foxes"
        f.pidDecode = true
        f.pidDegradeSigma = 0.3
        return f
    }

    private func shared(_ f: some PromptImageForm) -> [AnyHashable] {
        [
            f.prompt, f.negativePrompt, f.width, f.height, f.steps, f.guidance, f.quantize, f.loras.map(\.path),
            f.imagePath, f.imageStrength, f.board, f.pidDecode, f.pidDegradeSigma,
        ]
    }

    @Test func krea2KeepsEverySharedFieldThroughASave() {
        let settings = AppSettings(stored: .init())
        let form = filled(Krea2ParamsPanelState())
        settings.lastForms.krea2 = form.snapshot()
        let restored = Krea2ParamsPanelState()
        restored.applyDefaults(settings: settings, library: library)
        #expect(shared(restored) == shared(form))
        #expect(restored.seed == -1)
    }

    @Test func zimageKeepsEverySharedFieldAndItsVariantThroughASave() {
        let settings = AppSettings(stored: .init())
        let form = filled(ZImageParamsPanelState())
        form.variant = .zimage
        settings.lastForms.zimage = form.snapshot()
        let restored = ZImageParamsPanelState()
        restored.applyDefaults(settings: settings, library: library)
        #expect(shared(restored) == shared(form))
        #expect(restored.variant == .zimage)
    }

    /// A malformed field costs only itself, and falls back to its own family's default.
    @Test func aMalformedFieldKeepsItsFamilysDefault() throws {
        let json = Data(#"{"prompt":"a fox","steps":"eight","guidance":null,"pidDecode":true}"#.utf8)
        let krea = try JSONDecoder().decode(Krea2FormState.self, from: json)
        #expect(krea.prompt == "a fox")
        #expect(krea.steps == 8)
        #expect(krea.guidance == 1.0)
        #expect(krea.pidDecode)
        let zimage = try JSONDecoder().decode(ZImageFormState.self, from: json)
        #expect(zimage.prompt == "a fox")
        #expect(zimage.steps == 9)
        #expect(zimage.guidance == 3.5)
        #expect(zimage.variant == .zimageTurbo)
    }

    /// The saved form's keys are on disk: the shared decoder reads what the encoder writes.
    @Test func aSavedFormDecodesAsItWasWritten() throws {
        let form = filled(ZImageParamsPanelState())
        form.variant = .zimage
        let data = try JSONEncoder().encode(form.snapshot())
        let decoded = try JSONDecoder().decode(ZImageFormState.self, from: data)
        #expect(shared(decoded) == shared(form))
        #expect(decoded.variant == .zimage)
    }

    /// The keys as profiles on disk hold them. A rename that encoder and decoder
    /// agree on would still lose every saved form, so they are spelled out here.
    @Test func aSavedFormReadsTheKeysOnDisk() throws {
        let json = Data(#"""
        {"variant":"z-image","prompt":"a fox","negativePrompt":"blur","width":832,"height":1216,"steps":12,
         "guidance":2.5,"quantize":4,"loras":[{"path":"/loras/a.safetensors","strength":1,"enabled":true,
         "notes":""}],"imagePath":"/out/a.png","imageStrength":0.4,"board":"Foxes",
         "pidDecode":true,"pidDegradeSigma":0.3}
        """#.utf8)
        let expected = shared(filled(Krea2ParamsPanelState()))
        #expect(try shared(JSONDecoder().decode(Krea2FormState.self, from: json)) == expected)
        let zimage = try JSONDecoder().decode(ZImageFormState.self, from: json)
        #expect(shared(zimage) == expected)
        #expect(zimage.variant == .zimage)
    }

    @Test func krea2ReplaysEverySharedField() {
        let job = Krea2Job(
            prompt: "a fox", negativePrompt: "blur", width: 832, height: 1216, seed: 7, steps: 12,
            guidance: 2.5, quantize: 4, loras: [LoraEntry(path: "/loras/a.safetensors", modelFamily: .krea2)],
            imagePath: "/out/a.png", imageStrength: 0.4, board: "Foxes", pidDecode: true, pidDegradeSigma: 0.3
        )
        let form = Krea2ParamsPanelState()
        form.batchSeeds = [1, 2]
        form.apply(metadata: Krea2Metadata.from(job: job), newSeed: false)
        #expect(shared(form) == shared(filled(Krea2ParamsPanelState())))
        #expect(form.seed == 7)
        #expect(form.batchSeeds.isEmpty)
        form.apply(metadata: Krea2Metadata.from(job: job), newSeed: true)
        #expect(form.seed == -1)
    }

    @Test func zimageReplaysEverySharedFieldAndItsVariant() {
        let job = ZImageJob(
            modelVariant: .zimage, prompt: "a fox", negativePrompt: "blur", width: 832, height: 1216, seed: 7,
            steps: 12, guidance: 2.5, quantize: 4, loras: [LoraEntry(path: "/loras/a.safetensors", modelFamily: .krea2)],
            imagePath: "/out/a.png", imageStrength: 0.4, board: "Foxes", pidDecode: true, pidDegradeSigma: 0.3
        )
        let form = ZImageParamsPanelState()
        form.apply(metadata: ZImageMetadata.from(job: job), newSeed: false)
        #expect(shared(form) == shared(filled(ZImageParamsPanelState())))
        #expect(form.variant == .zimage)
        #expect(form.seed == 7)
    }

    /// A sidecar without LoRAs (written before they were recorded) keeps the form's own.
    @Test func aSidecarWithoutLorasKeepsTheFormsLoras() {
        let form = filled(Krea2ParamsPanelState())
        var meta = Krea2Metadata.from(job: Krea2Job(prompt: "a fox"))
        meta.loras = nil
        form.apply(metadata: meta, newSeed: false)
        #expect(form.loras.map(\.path) == ["/loras/a.safetensors"])
    }

    /// A saved Z-Image form holding another family's variant falls back to Turbo.
    @Test func aZImageFormWithAnotherFamilysVariantFallsBackToTurbo() throws {
        let json = Data(#"{"variant":"krea2","prompt":"a fox"}"#.utf8)
        let form = try JSONDecoder().decode(ZImageFormState.self, from: json)
        #expect(form.variant == .zimageTurbo)
        #expect(form.prompt == "a fox")
    }

    /// A generated image taken as the img2img source replaces a wildcard prompt with
    /// the prompt it was made from; a plain prompt stays.
    @Test func aGeneratedSourceReplacesAWildcardPrompt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let image = dir.appendingPathComponent("k.png").path
        MetadataSidecar.write(Krea2Metadata.from(job: Krea2Job(prompt: "a red fox", negativePrompt: "blur")), for: image)

        let form = Krea2ParamsPanelState()
        form.prompt = "a {red|blue} fox"
        form.adoptResolvedPromptForImg2Img(at: image)
        #expect(form.prompt == "a red fox")
        #expect(form.negativePrompt == "blur")

        form.prompt = "a plain fox"
        form.negativePrompt = ""
        form.adoptResolvedPromptForImg2Img(at: image)
        #expect(form.prompt == "a plain fox")
        #expect(form.negativePrompt.isEmpty)
    }

    /// An old sidecar without the optional fields replays as the form's defaults.
    @Test func aSparseSidecarReplaysAsDefaults() {
        let form = filled(Krea2ParamsPanelState())
        form.apply(metadata: Krea2Metadata.from(job: Krea2Job(prompt: "a fox", board: "")), newSeed: false)
        #expect(form.imagePath.isEmpty)
        #expect(form.imageStrength == 0.75)
        #expect(form.board.isEmpty)
        #expect(!form.pidDecode)
        #expect(form.pidDegradeSigma == 0)
        #expect(form.negativePrompt.isEmpty)
    }
}
