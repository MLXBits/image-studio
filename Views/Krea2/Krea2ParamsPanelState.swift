import Foundation

/// Persistable snapshot of the Krea 2 form, remembered across app launches.
/// Decoded defensively (a missing or malformed field keeps its default) so adding
/// a field never silently wipes a saved snapshot. Seed is intentionally not stored
/// — generation defaults to a fresh random seed on launch, matching Flux.
struct Krea2FormState: Codable, Equatable, PromptImageForm {
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 8
    var guidance: Double = 1.0
    var quantize: Int = 8
    var loras: [LoraEntry] = []
    var imagePath: String = ""
    var imageStrength: Double = 0.75
    var board: String = ""
    /// Decode with PiD instead of the VAE (output is 4x these dimensions).
    var pidDecode: Bool = false
    /// Latent degradation for PiD (0.0-0.8); ignored unless `pidDecode`.
    var pidDegradeSigma: Double = 0.0

    init() {}

    init(from decoder: Decoder) throws {
        try decodeSharedFields(from: decoder)
    }
}

/// Observable form state for the Krea 2 Turbo params panel.
@Observable
@MainActor
final class Krea2ParamsPanelState: PromptImagePanelState {
    typealias Sidecar = Krea2Metadata

    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var steps: Int = 8
    var guidance: Double = 1.0
    var seed: Int = -1
    var batchSeeds: [Int] = []
    var quantize: Int = 8
    /// Lives in Settings → Models → Krea 2, not the panel; ContentView pulls the
    /// current value at submit so live edits apply to the next run.
    var lowRam: Bool = false
    var loras: [LoraEntry] = []
    var imagePath: String = ""
    var imageStrength: Double = 0.75
    var board: String = ""
    /// Decode with PiD instead of the VAE (output is 4x these dimensions).
    var pidDecode: Bool = false
    /// Latent degradation for PiD (0.0-0.8); ignored unless `pidDecode`.
    var pidDegradeSigma: Double = 0.0

    var generateBlock: GenerateBlock? {
        .of(prompt: prompt)
    }

    /// Turbo runs at CFG 1.0, which ignores a negative prompt; above 1 it is sent.
    var sendsNegativePrompt: Bool {
        guidance != 1.0
    }

    /// Whether the panel offers a negative prompt and previews a template's: CFG on,
    /// and not on ComfyUI, whose Krea 2 graphs feed the negative input zeroed conditioning.
    func offersNegativePrompt(settings: AppSettings) -> Bool {
        sendsNegativePrompt && !settings.runsOnComfy(.krea2)
    }

    func applyDefaults(settings: AppSettings, library: LoraLibraryStore) {
        // Restore the last-used form across launches when present; otherwise fall
        // back to the model defaults from Settings → Models.
        if let s = settings.lastForms.krea2 {
            takeSharedFields(from: s)
            loras = s.loras.isEmpty ? library.defaultLoras(for: .krea2) : s.loras
            seed = -1
            return
        }
        let d = settings.resolvedDefaults(for: .krea2)
        steps = d.steps
        guidance = d.guidance
        quantize = d.quantize
        width = d.width
        height = d.height
        board = settings.defaultBoard
        seed = -1
        loras = library.defaultLoras(for: .krea2)
    }

    /// Captures the current form for cross-launch persistence (seed excluded).
    func snapshot() -> Krea2FormState {
        var s = Krea2FormState()
        s.copySharedFields(from: self)
        return s
    }

    /// Replays a completed generation's settings back into the form.
    /// `newSeed == true` (Remix) resets the seed to random; otherwise the original
    /// seed is restored. LoRAs are restored when present in the sidecar.
    func apply(metadata meta: Krea2Metadata, newSeed: Bool) {
        applySharedFields(of: meta, newSeed: newSeed)
    }

    /// Builds a job. `resolvedPrompt` supplies fully-resolved prompt text for
    /// wildcard batches; when nil, any wildcards collapse to a single sample.
    /// `customModelRepo` carries the picker's `Custom…` entry when a custom
    /// checkpoint is being loaded through the Krea 2 pipeline; empty otherwise.
    /// `size` overrides the panel's width and height for this job only.
    func makeJob(
        count: Int = 1,
        customModelRepo: String = "",
        resolvedPrompt: (positive: String, negative: String)? = nil,
        size: (width: Int, height: Int)? = nil
    ) -> Krea2Job {
        let finalPrompt = resolvedPrompt?.positive
            ?? WildcardExpander.expandVariants(prompt, count: 1).first ?? prompt
        let finalNegative = resolvedPrompt?.negative
            ?? WildcardExpander.expandVariants(negativePrompt, count: 1).first ?? negativePrompt
        let job = Krea2Job(
            customModelRepo: customModelRepo,
            prompt: finalPrompt,
            negativePrompt: finalNegative,
            width: size?.width ?? width,
            height: size?.height ?? height,
            seed: seed,
            steps: FluxModelVariant.krea2.clampedSteps(steps),
            guidance: guidance,
            quantize: quantize,
            lowRam: lowRam,
            loras: loras,
            imagePath: imagePath,
            imageStrength: imageStrength,
            board: board,
            pidDecode: pidDecode,
            pidDegradeSigma: pidDegradeSigma
        )
        job.applyBatchSeeds(count: count, typed: batchSeeds)
        return job
    }
}
