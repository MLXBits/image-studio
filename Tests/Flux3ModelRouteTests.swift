import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// FLUX 3 routes through the ungated mflux-community pre-saved repos (mflux layout) at every
/// precision — including BF16 — so the app never touches BFL's gated source repos. Distilled
/// klein has no CFG branch (`--guidance` omitted), both CLIs reject `--negative-prompt`, and
/// img2img/PiD args are silently dropped by mflux — pinned here alongside tool selection.
@MainActor
struct Flux3ModelRouteTests {
    private let ctx = JobRunContext(
        seed: 1, outputFile: "/tmp/out.png",
        stepwiseDir: FileManager.default.temporaryDirectory, promptFile: nil, python: nil, baseModelSupported: nil
    )
    private let lora = LoraEntry(path: "/tmp/style.safetensors", strength: 0.8)

    /// `AppSettings()` loads the developer's real settings.json. Clear its per-model
    /// overrides and point the cache at an empty temp folder, so a repo override or
    /// locally saved weights on this machine can't change which route a job takes.
    private func settings() -> AppSettings {
        let s = AppSettings()
        s.suspendPersistence()
        s.modelDefaults = [:]
        s.mfluxCacheDir = FakeRuntime.tempDirectory("route-defaults").path
        return s
    }

    private func job(model: FluxModelVariant, quantize: Int) -> FluxJob {
        FluxJob(model: model, prompt: "a panda", quantize: quantize)
    }

    /// The value after `flag` in `args`, or nil.
    private func value(after flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    // MARK: - Tool selection

    @Test(arguments: [false, true])
    func toolFollowsTheEditMode(isEdit: Bool) {
        #expect(FluxRunnerSpec.tool(job: FluxJob(model: .flux3Klein, prompt: "x", isEditMode: isEdit)) == (isEdit ? .flux3Edit : .flux3))
        #expect(FluxRunnerSpec.tool(job: FluxJob(model: .flux2Klein9B, prompt: "x", isEditMode: isEdit)) == (isEdit ? .flux2Edit : .flux2))
    }

    // MARK: - Published repo routing at every precision

    @Test(arguments: [
        (FluxModelVariant.flux3Klein, 0, "mflux-community/flux-3-image-klein-mflux-bf16"),
        (FluxModelVariant.flux3Klein, 8, "mflux-community/flux-3-image-klein-mflux-q8"),
        (FluxModelVariant.flux3Klein, 4, "mflux-community/flux-3-image-klein-mflux-q4"),
        (FluxModelVariant.flux3KleinBase, 0, "mflux-community/flux-3-image-klein-base-mflux-bf16"),
        (FluxModelVariant.flux3KleinBase, 8, "mflux-community/flux-3-image-klein-base-mflux-q8"),
        (FluxModelVariant.flux3KleinBase, 4, "mflux-community/flux-3-image-klein-base-mflux-q4"),
    ])
    func oneShotLoadsThePublishedRepo(model: FluxModelVariant, quantize: Int, repo: String) throws {
        let args = FluxRunnerSpec.buildArgs(job: job(model: model, quantize: quantize), ctx: ctx, settings: settings())
        let i = try #require(args.firstIndex(of: "--model"))
        #expect(args[i + 1] == repo)
        // A level would re-quantize from the base; the repo carries its own precision.
        #expect(!args.contains("--quantize"))
        // The community name (".../flux-3-image-klein-mflux-q8") matches no "flux3*" alias, so
        // mflux cannot infer the root config — --base-model must ride along unconditionally,
        // without depending on a probe that can time out on a cold interpreter.
        let iBase = try #require(args.firstIndex(of: "--base-model"))
        let expectedKey = model == .flux3Klein ? "flux3-image-klein" : "flux3-image-klein-base"
        #expect(args[iBase + 1] == expectedKey)
    }

    // MARK: - Warm driver

    /// FLUX 3 text-to-image runs on the warm driver like FLUX.2, through the driver's own
    /// "flux3" adapter. The community repo names match no alias mflux can infer from, so the
    /// request names the root config, as the CLI's `--base-model` does.
    @Test(arguments: [
        (FluxModelVariant.flux3Klein, "mflux-community/flux-3-image-klein-mflux-q8", "flux3-image-klein"),
        (FluxModelVariant.flux3KleinBase, "mflux-community/flux-3-image-klein-base-mflux-q8", "flux3-image-klein-base"),
    ])
    func flux3TextToImageRunsOnTheWarmDriver(model: FluxModelVariant, repo: String, baseKey: String) throws {
        let request = try #require(FluxRunnerSpec.driverRequest(job: job(model: model, quantize: 8), ctx: ctx, settings: settings()))
        #expect(request.family == "flux3")
        #expect(request.model == repo)
        #expect(request.baseModel == baseKey)
        #expect(request.quantize == nil)
        // The family leads the fingerprint, so a FLUX 3 job never reuses a resident FLUX.2 model.
        #expect(request.fingerprint.hasPrefix("flux3|\(baseKey)|\(repo)|"))
    }

    @Test func flux2RequestsKeepTheirAdapterAndNameTheirBaseModel() throws {
        let request = try #require(FluxRunnerSpec.driverRequest(
            job: job(model: .flux2Klein9B, quantize: 8),
            ctx: ctx,
            settings: settings()
        ))
        #expect(request.family == "flux2")
        #expect(request.baseModel == "flux2-klein-9b")
        #expect(request.fingerprint.hasPrefix("flux2|"))
    }

    /// A repo override's name need not carry an alias mflux can infer from, so the warm
    /// request names the variant it stands in for, as the CLI's `--base-model` does.
    @Test(arguments: [FluxModelVariant.flux2Klein4B, .flux3KleinBase])
    func aRepoOverrideRunsWarmAsTheVariantItReplaces(model: FluxModelVariant) throws {
        let s = settings()
        var defaults = s.defaults(for: model)
        defaults.modelRepoOverride = "org/my-tune"
        s.updateDefaults(defaults, for: model)
        let request = try #require(FluxRunnerSpec.driverRequest(job: job(model: model, quantize: 8), ctx: ctx, settings: s))
        #expect(request.model == "org/my-tune")
        #expect(request.baseModel == model.mfluxModelID)
        #expect(request.quantize == nil)
    }

    /// One override shared by two variants must not let the second reuse the first's resident
    /// model: the base model the driver resolves it as is part of the warm identity.
    @Test func oneOverrideForTwoVariantsKeepsTwoFingerprints() throws {
        let s = settings()
        for model in [FluxModelVariant.flux3Klein, .flux3KleinBase] {
            var defaults = s.defaults(for: model)
            defaults.modelRepoOverride = "org/my-tune"
            s.updateDefaults(defaults, for: model)
        }
        let klein = try #require(FluxRunnerSpec.driverRequest(job: job(model: .flux3Klein, quantize: 8), ctx: ctx, settings: s))
        let base = try #require(FluxRunnerSpec.driverRequest(job: job(model: .flux3KleinBase, quantize: 8), ctx: ctx, settings: s))
        #expect(klein.model == base.model)
        #expect(klein.fingerprint != base.fingerprint)
    }

    /// The warm request drops what `buildArgs` drops for FLUX 3: a stale img2img source and PiD
    /// decode both survive a model switch in the job's state.
    @Test func theWarmRequestDropsWhatTheFlux3CliDrops() throws {
        let stale = FluxJob(model: .flux3Klein, prompt: "a panda", quantize: 8, imagePath: "/tmp/stale.png", pidDecode: true)
        let request = try #require(FluxRunnerSpec.driverRequest(job: stale, ctx: ctx, settings: settings()))
        let clean = try #require(FluxRunnerSpec.driverRequest(job: job(model: .flux3Klein, quantize: 8), ctx: ctx, settings: settings()))
        #expect(request.fingerprint == clean.fingerprint)
        #expect(request.imagePath == nil)
        #expect(request.imageStrength == nil)
        #expect(!request.pidDecode)
    }

    /// An edit runs on the warm driver with its references, under the same fingerprint as a
    /// text-to-image job: one resident model serves both modes, so switching between them
    /// never reloads. FLUX.2 and FLUX 3 alike.
    @Test(arguments: [FluxModelVariant.flux3Klein, .flux3KleinBase, .flux2Klein9B, .flux2KleinBase4B])
    func editsShareTheWarmModelWithTextToImage(model: FluxModelVariant) throws {
        let edit = FluxJob(model: model, prompt: "x", quantize: 8, isEditMode: true, editImagePaths: ["/tmp/a.png", "/tmp/b.png"])
        let request = try #require(FluxRunnerSpec.driverRequest(job: edit, ctx: ctx, settings: settings()))
        let txt2img = try #require(FluxRunnerSpec.driverRequest(job: job(model: model, quantize: 8), ctx: ctx, settings: settings()))
        #expect(request.imagePaths == ["/tmp/a.png", "/tmp/b.png"])
        #expect(request.imagePath == nil)
        #expect(request.fingerprint == txt2img.fingerprint)
        #expect(txt2img.imagePaths == nil)
    }

    /// An edit with no reference stays on the CLI, which handles it its own way.
    @Test(arguments: [FluxModelVariant.flux3Klein, .flux2Klein9B])
    func anEditWithNoReferenceStaysOnTheCli(model: FluxModelVariant) {
        let edit = FluxJob(model: model, prompt: "x", quantize: 8, isEditMode: true)
        #expect(FluxRunnerSpec.driverRequest(job: edit, ctx: ctx, settings: settings()) == nil)
    }

    /// Low RAM streams weights from disk, one-shot by design, for every FLUX model.
    @Test(arguments: [FluxModelVariant.flux3Klein, .flux3KleinBase, .flux2Klein9B])
    func lowRamStaysOnTheCli(model: FluxModelVariant) {
        let lowRam = FluxJob(model: model, prompt: "x", quantize: 8, lowRam: true)
        #expect(FluxRunnerSpec.driverRequest(job: lowRam, ctx: ctx, settings: settings()) == nil)
    }

    // MARK: - CLI quirk gating

    @Test func distilledKleinOmitsGuidanceButBaseKeepsIt() {
        let klein = FluxRunnerSpec.buildArgs(job: job(model: .flux3Klein, quantize: 8), ctx: ctx, settings: settings())
        #expect(!klein.contains("--guidance"))
        let base = FluxRunnerSpec.buildArgs(job: job(model: .flux3KleinBase, quantize: 8), ctx: ctx, settings: settings())
        #expect(base.contains("--guidance"))
    }

    @Test func negativePromptIsDroppedForFlux3ButKeptElsewhere() {
        let f3 = FluxJob(model: .flux3KleinBase, prompt: "x", negativePrompt: "blurry", quantize: 8)
        #expect(!FluxRunnerSpec.buildArgs(job: f3, ctx: ctx, settings: settings()).contains("--negative-prompt"))
        // Z-Image is the only builtin with negative-prompt support here; custom checkpoints keep it too.
        let z = FluxJob(model: .zimage, prompt: "x", negativePrompt: "blurry")
        #expect(FluxRunnerSpec.buildArgs(job: z, ctx: ctx, settings: settings()).contains("--negative-prompt"))
    }

    @Test func staleImg2imgStateIsDroppedForFlux3() {
        let stale = FluxJob(model: .flux3Klein, prompt: "x", quantize: 8, imagePath: "/tmp/stale.png")
        #expect(!FluxRunnerSpec.buildArgs(job: stale, ctx: ctx, settings: settings()).contains("--image-path"))
    }

    @Test func editModeStillPassesItsImages() {
        let j = FluxJob(model: .flux3KleinBase, prompt: "x", quantize: 8, isEditMode: true, editImagePaths: ["/tmp/a.png"])
        let args = FluxRunnerSpec.buildArgs(job: j, ctx: ctx, settings: settings())
        #expect(args.contains("--image-paths"))
        #expect(!args.contains("--image-path"))
    }

    @Test func pidDecodeIsDroppedForFlux3() {
        let f3 = FluxJob(model: .flux3Klein, prompt: "x", quantize: 8, pidDecode: true)
        #expect(!FluxRunnerSpec.buildArgs(job: f3, ctx: ctx, settings: settings()).contains("--pid-decode"))
        let f2 = FluxJob(model: .flux2Klein9B, prompt: "x", pidDecode: true)
        #expect(FluxRunnerSpec.buildArgs(job: f2, ctx: ctx, settings: settings()).contains("--pid-decode"))
    }

    // MARK: - Custom checkpoints and LoRAs

    @Test(arguments: [FluxModelVariant.flux3Klein, .flux3KleinBase])
    func customCheckpointNamesItsFlux3BaseUnconditionally(base: FluxModelVariant) throws {
        // A FLUX 3 fine-tune must not depend on the interpreter probe answering in time —
        // any runtime with the flux3 CLI accepts --base-model, so it rides along always.
        let j = FluxJob(
            model: .custom,
            customModelRepo: "/tmp/ft.safetensors",
            customBaseModel: base,
            prompt: "x"
        )
        let args = FluxRunnerSpec.buildArgs(job: j, ctx: ctx, settings: settings())
        let i = try #require(args.firstIndex(of: "--model"))
        #expect(args[i + 1] == "/tmp/ft.safetensors")
        let iBase = try #require(args.firstIndex(of: "--base-model"))
        #expect(args[iBase + 1] == base.mfluxModelID)
    }

    // MARK: - LoRAs

    /// FLUX 3 takes the same `--lora-paths`/`--lora-scales` as FLUX.2, in both modes. A LoRA for
    /// the wrong FLUX version is the user's to fix: mflux stops on it.
    @Test(arguments: [false, true])
    func flux3CliCarriesLoras(isEdit: Bool) {
        let f3 = FluxJob(
            model: .flux3Klein, prompt: "x", loras: [lora], quantize: 8,
            isEditMode: isEdit, editImagePaths: isEdit ? ["/tmp/a.png"] : []
        )
        let args = FluxRunnerSpec.buildArgs(job: f3, ctx: ctx, settings: settings())
        #expect(value(after: "--lora-paths", in: args) == "/tmp/style.safetensors")
        #expect(value(after: "--lora-scales", in: args) == "0.80")
        // Control at quantize 0: FLUX.2 has no published repo there, so this path builds its
        // args without touching the interpreter probe.
        let f2 = FluxJob(model: .flux2Klein9B, prompt: "x", loras: [lora], quantize: 0)
        #expect(FluxRunnerSpec.buildArgs(job: f2, ctx: ctx, settings: settings()).contains("--lora-paths"))
    }

    @Test func flux3DropsUnusableLoras() {
        let unusable = [
            LoraEntry(path: "/tmp/off.safetensors", enabled: false),
            LoraEntry(path: "  "),
            LoraEntry(path: "/tmp/krea.safetensors", modelFamily: .krea2),
        ]
        let f3 = FluxJob(model: .flux3Klein, prompt: "x", loras: unusable, quantize: 8)
        #expect(!FluxRunnerSpec.buildArgs(job: f3, ctx: ctx, settings: settings()).contains("--lora-paths"))
    }

    /// The warm model's identity includes its LoRAs, so changing the stack reloads it.
    @Test func flux3WarmRequestCarriesLoras() throws {
        let withLora = FluxJob(model: .flux3Klein, prompt: "a panda", loras: [lora], quantize: 8)
        let request = try #require(FluxRunnerSpec.driverRequest(job: withLora, ctx: ctx, settings: settings()))
        let plain = try #require(FluxRunnerSpec.driverRequest(job: job(model: .flux3Klein, quantize: 8), ctx: ctx, settings: settings()))
        #expect(request.loraPaths == ["/tmp/style.safetensors"])
        #expect(request.loraScales == [0.8])
        #expect(request.fingerprint != plain.fingerprint)
    }

    /// The warm request sends the 2-decimal strength the fingerprint keys on, not the slider's raw value.
    @Test func flux3WarmRequestRoundsLoraScales() throws {
        var fine = lora
        fine.strength = 0.8034
        let j = FluxJob(model: .flux3Klein, prompt: "a panda", loras: [fine], quantize: 8)
        let request = try #require(FluxRunnerSpec.driverRequest(job: j, ctx: ctx, settings: settings()))
        #expect(request.loraScales == [0.8])
    }

    /// A FLUX 3 fine-tune applies LoRAs too, and the sandbox grants the run their files.
    @Test func customFlux3AppliesLoras() {
        let j = FluxJob(
            model: .custom, customModelRepo: "/tmp/ft.safetensors", customBaseModel: .flux3KleinBase,
            prompt: "x", loras: [lora]
        )
        #expect(FluxRunnerSpec.buildArgs(job: j, ctx: ctx, settings: settings()).contains("--lora-paths"))
        #expect(FluxRunnerSpec.accessPaths(job: j).contains("/tmp/style.safetensors"))
    }

    // MARK: - Catalog facts

    @Test func probeKeysDisambiguateFromFlux2() {
        #expect(FluxModelVariant.flux3Klein.probeKey == "flux3")
        #expect(FluxModelVariant.flux3KleinBase.probeKey == "flux3-base")
    }

    @Test func sizesMatchTheCommunityRepos() {
        for model in [FluxModelVariant.flux3Klein, .flux3KleinBase] {
            #expect(model.approximateSizeGB(quantize: 0) == 18.5)
            #expect(model.approximateSizeGB(quantize: 8) == 9.9)
            #expect(model.approximateSizeGB(quantize: 4) == 5.3)
        }
    }

    @Test func defaultsAndFamily() {
        #expect(FluxModelVariant.flux3Klein.defaultSteps == 16)
        #expect(FluxModelVariant.flux3KleinBase.defaultSteps == 50)
        #expect(!FluxModelVariant.flux3Klein.supportsGuidance)
        #expect(FluxModelVariant.flux3KleinBase.supportsGuidance)
        #expect(FluxModelVariant.flux3Klein.family == .flux)
        #expect(FluxModelVariant.flux3KleinBase.family == .flux)
    }

    // MARK: - Which routes wait for the --base-model probe

    /// FLUX 3 routes pass --base-model unconditionally, so they never wait on the probe
    /// after launch or an interpreter change. (The bare registry name never passes it either,
    /// but no stock level reaches it now: FLUX.2 BF16 loads its published repo too.)
    @Test func routesThatNeverAskTheProbeDoNotWaitOnIt() {
        let s = settings()
        #expect(!FluxModelRoute.registry.needsBaseModelProbe)
        #expect(FluxRunnerSpec.modelRoute(job: job(model: .flux2Klein9B, quantize: 0), settings: s).needsBaseModelProbe)
        #expect(!FluxRunnerSpec.modelRoute(job: job(model: .flux3Klein, quantize: 8), settings: s).needsBaseModelProbe)
        #expect(!FluxRunnerSpec.modelRoute(job: job(model: .flux3KleinBase, quantize: 0), settings: s).needsBaseModelProbe)
        let flux3Custom = FluxJob(model: .custom, customModelRepo: "org/tune", customBaseModel: .flux3Klein)
        #expect(!FluxRunnerSpec.modelRoute(job: flux3Custom, settings: s).needsBaseModelProbe)
    }

    @Test func routesGatedByTheProbeWaitOnIt() throws {
        let s = settings()
        let flux2Custom = FluxJob(model: .custom, customModelRepo: "org/tune", customBaseModel: .flux2Klein4B)
        #expect(FluxRunnerSpec.modelRoute(job: flux2Custom, settings: s).needsBaseModelProbe)
        // A pre-quantized klein repo has no baseKey, so it's probe-gated.
        #expect(FluxRunnerSpec.modelRoute(job: job(model: .flux2Klein9B, quantize: 8), settings: s).needsBaseModelProbe)

        // Locally saved weights.
        let cache = FakeRuntime.tempDirectory("route")
        s.mfluxCacheDir = cache.path
        let saved = FluxModelVariant.flux2KleinBase4B.savedModelPath(quantize: 4, in: s.effectiveMfluxCacheDir)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        try Data().write(to: saved.appendingPathComponent("model.safetensors"))
        #expect(FluxRunnerSpec.modelRoute(job: job(model: .flux2KleinBase4B, quantize: 4), settings: s).needsBaseModelProbe)

        var defaults = s.defaults(for: .flux2Klein4B)
        defaults.modelRepoOverride = "org/klein-override"
        s.updateDefaults(defaults, for: .flux2Klein4B)
        #expect(FluxRunnerSpec.modelRoute(job: job(model: .flux2Klein4B, quantize: 0), settings: s).needsBaseModelProbe)
    }

    // MARK: - Upsample prompt

    /// A job queued for ComfyUI's upsampler can still run locally if Settings changed meanwhile. mflux has no
    /// FLUX 3 upsampler, so the flag is cleared (the sidecar then records no upsample) and the log says why.
    @Test func willRunLocallyClearsUpsample() {
        let job = FluxJob(model: .flux3Klein, prompt: "a panda", upsamplePrompt: true)
        FluxRunnerSpec.willRunLocally(job: job)
        #expect(!job.upsamplePrompt)
        #expect(job.log.contains("Upsample prompt skipped"))
    }

    @Test func willRunLocallyLeavesAPlainJob() {
        let job = FluxJob(model: .flux3Klein, prompt: "a panda")
        FluxRunnerSpec.willRunLocally(job: job)
        #expect(job.log.isEmpty)
    }

    @Test func sidecarRecordsUpsampleOnlyWhenOn() {
        #expect(GenerationMetadata.from(job: FluxJob(model: .flux3Klein, upsamplePrompt: true)).upsamplePrompt == true)
        #expect(GenerationMetadata.from(job: FluxJob(model: .flux3Klein)).upsamplePrompt == nil)
    }

    // MARK: - Edit size

    /// FLUX 3 edits on the reference whose grid matches the canvas, so an edit takes its first reference's
    /// size (mflux's default with no --width/--height); a job size that matched another reference would copy it.
    @Test(arguments: [FluxModelVariant.flux3Klein, .flux3KleinBase])
    func aFlux3EditFollowsItsFirstReference(model: FluxModelVariant) throws {
        let edit = FluxJob(
            model: model, prompt: "x", width: 1024, height: 1024, quantize: 8, isEditMode: true,
            editImagePaths: ["/tmp/a.png", "/tmp/b.png"]
        )
        #expect(edit.followsReferenceSize)
        let args = FluxRunnerSpec.buildArgs(job: edit, ctx: ctx, settings: settings())
        #expect(!args.contains("--width") && !args.contains("--height"))
        let request = try #require(FluxRunnerSpec.driverRequest(job: edit, ctx: ctx, settings: settings()))
        #expect(request.width == nil && request.height == nil)
    }

    @Test func otherRunsKeepTheirSize() throws {
        let txt2img = FluxJob(model: .flux3Klein, prompt: "x", width: 832, height: 1216, quantize: 8)
        let flux2Edit = FluxJob(
            model: .flux2Klein4B, prompt: "x", width: 832, height: 1216, quantize: 8, isEditMode: true,
            editImagePaths: ["/tmp/a.png"]
        )
        for job in [txt2img, flux2Edit] {
            #expect(!job.followsReferenceSize)
            let args = FluxRunnerSpec.buildArgs(job: job, ctx: ctx, settings: settings())
            #expect(args.contains("--width") && args.contains("832"))
            let request = try #require(FluxRunnerSpec.driverRequest(job: job, ctx: ctx, settings: settings()))
            #expect(request.width == 832 && request.height == 1216)
        }
    }
}
