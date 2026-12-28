import Foundation

/// Mutable, observable state backing the FLUX params panel — the live form values
/// the user edits before queueing a job. Knows how to seed itself from saved
/// defaults, replay a gallery item's metadata, and mint a ``FluxJob``.
@Observable
final class ParamsPanelState {
    var model: FluxModelVariant = .flux2Klein9B
    /// Repo ID or local path backing the `custom` picker entry.
    var customModelRepo: String = ""
    /// Which known model a custom checkpoint loads as — it decides the pipeline,
    /// params panel and runner, and for Flux targets also supplies `--base-model`.
    var customBaseModel: FluxModelVariant = .flux2Klein9B
    var prompt: String = ""
    var negativePrompt: String = ""
    var width: Int = 1024
    var height: Int = 1024
    var seed: Int = -1
    var steps: Int = 4
    var guidance: Double = 1.0
    var quantize: Int = 8
    var lowRam: Bool = false
    var loras: [LoraEntry] = []
    var imagePath: String = ""
    var imageStrength: Double = 0.75
    var isEditMode: Bool = false
    var editImagePaths: [String] = []
    var board: String = ""
    /// Decode with PiD instead of the VAE (output is 4x these dimensions).
    var pidDecode: Bool = false
    /// Latent degradation for PiD (0.0-0.8); ignored unless `pidDecode`.
    var pidDegradeSigma: Double = 0.0
    /// Run ComfyUI's FLUX 3 prompt upsampler before encoding. A job carries it only as FLUX 3 on ComfyUI.
    var upsamplePrompt: Bool = false
    /// The FLUX backend runs this form's model on ComfyUI. GenerateAction sets it at submit.
    var routesToComfy: Bool = false
    /// FLUX 3 layout boxes for Generate.
    var layout: [Flux3LayoutElement] = []
    /// FLUX 3 layout boxes for Edit.
    var editLayout: [Flux3LayoutElement] = []
    /// The Flux model `steps` and `guidance` were set on, or nil while the form runs as another
    /// family (``retune(settings:)``).
    @ObservationIgnored var tuningModel: FluxModelVariant?
    /// Other Flux models' last steps and guidance.
    @ObservationIgnored var shelvedTuning: [FluxModelVariant: FluxTuning] = [:]

    /// The list the current mode edits: Edit's or Generate's.
    var activeLayout: [Flux3LayoutElement] {
        get { isEditMode ? editLayout : layout }
        set {
            if isEditMode {
                editLayout = newValue
            } else {
                layout = newValue
            }
        }
    }

    /// Layout boxes apply only when the form runs as FLUX 3.
    var showsLayout: Bool {
        loadsAs.isFlux3
    }

    /// Boxes turn the upsampler off for the job; the saved toggle is left alone.
    var layoutBlocksUpsample: Bool {
        showsLayout && !activeLayout.isEmpty
    }

    /// The pipeline this selection generates through. A custom checkpoint runs as
    /// whatever family it is loaded as, so its target — not `custom` itself —
    /// picks the runner, panel and queue.
    var modelFamily: ModelFamily {
        loadsAs.family
    }

    /// The variant this selection runs as: a custom checkpoint's target, else the
    /// picked model. The runner decides FLUX 3's rules (no img2img, no PiD) by it.
    var loadsAs: FluxModelVariant {
        model == .custom ? customBaseModel : model
    }

    /// The custom repo/path, trimmed, or "" when this isn't a custom selection.
    /// Jobs take it verbatim as their model source.
    var effectiveCustomRepo: String {
        model == .custom ? customModelRepo.trimmingCharacters(in: .whitespaces) : ""
    }

    /// Whether the job sends the negative prompt, as the runner decides it.
    var sendsNegativePrompt: Bool {
        model.sendsNegativePrompt(loadsAs: loadsAs)
    }

    /// Whether the Guidance control applies: not on a distilled pick, nor on a
    /// target the runner sends no guidance to (a custom FLUX 3).
    var takesGuidance: Bool {
        !model.isDistilled && loadsAs.supportsGuidance
    }

    /// False for a FLUX 3 edit, which takes its first reference's size (`FluxJob.followsReferenceSize`).
    var showsSizePicker: Bool {
        !(isEditMode && loadsAs.isFlux3)
    }

    var generateBlock: GenerateBlock? {
        .of(prompt: prompt, needsReference: isEditMode && editImagePaths.isEmpty)
    }

    /// Upsample prompt turns on only once the upsampler's CLIP file is set, but always turns off: a saved "on"
    /// whose file was since cleared must not leave a checked toggle the user can't clear.
    func canToggleUpsample(upsamplerReady: Bool) -> Bool {
        upsamplerReady || upsamplePrompt
    }

    /// Clears the img2img image when the form runs as FLUX 3, which has no img2img:
    /// the panel hides it there, and the gallery would keep it locked.
    func dropUnusableImg2ImgSource() {
        if loadsAs.isFlux3 {
            imagePath = ""
        }
    }

    func applyDefaults(settings: AppSettings, library: LoraLibraryStore) {
        let m = settings.lastModel
        model = m
        customModelRepo = settings.lastCustomModelRepo
        customBaseModel = settings.lastCustomBaseModel
        // A custom checkpoint starts from the model it loads as, as the reset does.
        let d = settings.resolvedDefaults(for: loadsAs)
        let last = settings.lastForms.flux
        quantize = last.quantize ?? d.quantize
        board = settings.defaultBoard
        width = last.width ?? d.width
        height = last.height ?? d.height
        steps = d.steps
        guidance = d.guidance
        loadTuning(last.tuning, settings: settings)
        seed = -1
        lowRam = settings.resolvedDefaults(for: m).lowRam
        negativePrompt = ""
        // Build last-run lookup (safe against duplicate paths). Only include FLUX LoRAs —
        // the last-run list may contain Ideogram entries that the Flux runner must not receive.
        let fluxDefaultLoras = library.defaultLoras(for: .flux)
        let fluxLastLoras = (last.loras ?? []).filter { $0.modelFamily == .flux }
        let lastByPath = Dictionary(
            fluxLastLoras.map { ($0.path, $0) }
        ) { first, _ in first }
        let defaultPaths = Set(fluxDefaultLoras.map(\.path))
        // Global defaults with enabled/strength restored from last run (notes stay from defaults).
        var loraResult = fluxDefaultLoras.map { global -> LoraEntry in
            guard let last = lastByPath[global.path] else { return global }
            var e = global; e.enabled = last.enabled; e.strength = last.strength; return e
        }
        // Session-only loras (added during a run but not in global defaults) persist across launches.
        loraResult += fluxLastLoras.filter { !defaultPaths.contains($0.path) }
        loras = loraResult
        prompt = last.prompt ?? ""
        upsamplePrompt = last.upsamplePrompt ?? false
        // Only the boxes the prompt sends, so none is dropped unseen.
        layout = Flux3Layout.sendable(last.layout ?? [], isEdit: false)
        editLayout = Flux3Layout.sendable(last.editLayout ?? [], isEdit: true)
    }

    /// The form as ``LastForms`` saves it.
    func snapshot() -> FluxFormState {
        FluxFormState(
            prompt: prompt, loras: loras, width: width, height: height, quantize: quantize,
            upsamplePrompt: upsamplePrompt,
            layout: layout.isEmpty ? nil : layout, editLayout: editLayout.isEmpty ? nil : editLayout,
            tuning: savedTuning
        )
    }

    /// Re-reads Low RAM for the picked model. Called just before a job is built so a
    /// Settings edit lands on this run rather than only on the next launch. It is read
    /// at launch and on a model change, and nowhere else, so a mid-session toggle was
    /// silently ignored for the rest of the session.
    func applyMemoryDefaults(settings: AppSettings) {
        lowRam = settings.resolvedDefaults(for: model).lowRam
    }

    /// The one adoption path for a new img2img source (drop, paste, "Use in img2img"):
    /// routes `path` through `settings.adoptSourceImage(_:)`, then adopts its resolved prompt.
    func adoptImg2ImgSource(_ path: String, settings: AppSettings) {
        imagePath = settings.adoptSourceImage(path)
        adoptResolvedPromptForImg2Img(at: path)
    }

    /// When a generated candidate becomes the img2img reference while the
    /// prompt box still holds wildcards, adopt that candidate's resolved
    /// prompt so refinement varies the exact base (and collapses to one job)
    /// instead of re-sampling. No-op for external images (no sidecar) or a
    /// hand-written plain prompt.
    func adoptResolvedPromptForImg2Img(at path: String) {
        guard WildcardExpander.containsWildcards(prompt),
              let meta = MetadataSidecar.read(GenerationMetadata.self, for: path) else { return }
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt
    }

    func apply(metadata meta: GenerationMetadata, newSeed: Bool) {
        writeTuning {
            model = meta.model
            customModelRepo = meta.customModelRepo
            customBaseModel = meta.customBaseModel
            steps = meta.steps
            guidance = meta.guidance
        }
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt
        width = meta.width
        height = meta.height
        quantize = meta.quantize
        lowRam = meta.lowRam
        imagePath = meta.imagePath
        imageStrength = meta.imageStrength
        // An edit is only reproducible with its references, and its prompt is an
        // instruction ("put her in a red coat") that txt2img has no way to honor,
        // so the mode follows what the sidecar recorded.
        editImagePaths = meta.editImagePaths ?? []
        isEditMode = !editImagePaths.isEmpty
        loras = meta.loras
        board = meta.board ?? ""
        pidDecode = meta.pidDecode ?? false
        pidDegradeSigma = meta.pidDegradeSigma ?? 0.0
        upsamplePrompt = meta.upsamplePrompt ?? false
        // Replay reproduces the image, so a sidecar without boxes clears that mode's list. A hand-edited
        // sidecar can hold boxes the prompt would drop: the canvas shows only the ones it sends.
        if editImagePaths.isEmpty {
            layout = Flux3Layout.sendable(meta.layout ?? [], isEdit: false)
        } else {
            editLayout = Flux3Layout.sendable(meta.layout ?? [], isEdit: true)
        }
        seed = newSeed ? -1 : meta.seed
        // A sidecar from before the panel hid it can record an image FLUX 3 can't use.
        dropUnusableImg2ImgSource()
    }

    /// Prompt + negative with the active templates chained on, before
    /// wildcard resolution. Wildcards resolve after templates so template
    /// text can carry {a|b} groups too.
    ///
    /// `overriding` substitutes a prompt from elsewhere — a scenario-generator roll —
    /// for the one in the field, so a queued batch is templated exactly like a typed
    /// prompt would be.
    func templatedPrompts(
        templates: [PromptTemplate],
        overriding overridePrompt: String? = nil
    ) -> (positive: String, negative: String) {
        PromptStyling.apply(
            templates, prompt: overridePrompt ?? prompt, negative: negativePrompt,
            sendsNegativePrompt: sendsNegativePrompt
        )
    }

    /// Builds a job. `resolvedPrompt` supplies fully-resolved prompt text
    /// (templates + wildcards already applied) for wildcard batches; when nil,
    /// templates are applied and any wildcards collapse to a single sample.
    /// `size` overrides the panel's width and height for this job only.
    func makeJob(
        count: Int = 1,
        templates: [PromptTemplate] = [],
        resolvedPrompt: (positive: String, negative: String)? = nil,
        size: (width: Int, height: Int)? = nil
    ) -> FluxJob {
        let seeds: [Int] = count > 1
            ? RunnerSupport.randomSeeds(count: count)
            : []
        let finalPrompt: String
        let finalNegative: String
        if let resolvedPrompt {
            finalPrompt = resolvedPrompt.positive
            finalNegative = resolvedPrompt.negative
        } else {
            let templated = templatedPrompts(templates: templates)
            finalPrompt = WildcardExpander.expandVariants(templated.positive, count: 1).first ?? templated.positive
            finalNegative = WildcardExpander.expandVariants(templated.negative, count: 1).first ?? templated.negative
        }
        let jobLayout = showsLayout ? activeLayout : []
        return FluxJob(
            model: model,
            customModelRepo: customModelRepo,
            customBaseModel: customBaseModel,
            prompt: finalPrompt,
            negativePrompt: finalNegative,
            width: size?.width ?? width,
            height: size?.height ?? height,
            seed: seed,
            seeds: seeds,
            steps: model.clampedSteps(steps),
            guidance: guidance,
            loras: loras,
            quantize: quantize,
            lowRam: lowRam,
            imagePath: imagePath,
            imageStrength: imageStrength,
            isEditMode: isEditMode,
            editImagePaths: editImagePaths,
            board: board,
            pidDecode: pidDecode,
            pidDegradeSigma: pidDegradeSigma,
            upsamplePrompt: upsamplePrompt && loadsAs.isFlux3 && routesToComfy && jobLayout.isEmpty,
            layout: jobLayout,
            layoutNote: layoutNote(for: jobLayout, size: size)
        )
    }

    /// Says so when a Generate job's aspect differs from the form's, which the boxes were drawn for.
    private func layoutNote(for jobLayout: [Flux3LayoutElement], size: (width: Int, height: Int)?) -> String? {
        guard !isEditMode, !jobLayout.isEmpty, let size, size.width * height != size.height * width else { return nil }
        return "Layout boxes were drawn for \(width)×\(height); this job is \(size.width)×\(size.height), "
            + "so they stretch to fit."
    }
}
