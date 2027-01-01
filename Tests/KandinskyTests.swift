import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The Kandinsky ImageSR family: what mflux is asked for, what is saved, and what its
/// settings remember. `ComfyKandinskyWorkflowTests` covers the server's graph.
@MainActor
struct KandinskyTests {
    private let ctx = JobRunContext(
        seed: 0, outputFile: "/out/k.png", stepwiseDir: URL(fileURLWithPath: "/tmp/s"), promptFile: nil, python: nil
    )

    private func settings(cacheGB: Double = 0) -> AppSettings {
        let settings = AppSettings(stored: .init())
        settings.suspendPersistence()
        settings.mlxCacheLimitGB = cacheGB
        return settings
    }

    @Test(arguments: [
        (false, 0, "mflux-community/kandinsky-imagesr-2.0-mflux-bf16", "kandinsky-imagesr-2.0"),
        (false, 8, "mflux-community/kandinsky-imagesr-2.0-mflux-q8", "kandinsky-imagesr-2.0"),
        (false, 4, "mflux-community/kandinsky-imagesr-2.0-mflux-q4", "kandinsky-imagesr-2.0"),
        (true, 0, "mflux-community/kandinsky-imagesr-2.0-flash-mflux-bf16", "kandinsky-imagesr-2.0-flash"),
        (true, 8, "mflux-community/kandinsky-imagesr-2.0-flash-mflux-q8", "kandinsky-imagesr-2.0-flash"),
        (true, 4, "mflux-community/kandinsky-imagesr-2.0-flash-mflux-q4", "kandinsky-imagesr-2.0-flash"),
    ])
    func eachSizeAndPrecisionLoadsItsOwnRepo(isFlash: Bool, quantize: Int, repo: String, base: String) {
        let job = KandinskyJob(sourcePath: "/in/a.png", scale: 4, creativity: 6, isFlash: isFlash, quantize: quantize)
        #expect(KandinskyRunnerSpec.buildArgs(job: job, ctx: ctx, settings: settings()) == [
            "--model", repo, "--base-model", base, "--image-path", "/in/a.png",
            "--upscale-factor", "4", "--creativity", "6", "--output", "/out/k.png",
        ])
    }

    @Test func theCacheLimitIsPassedWhenSet() {
        let args = KandinskyRunnerSpec.buildArgs(job: KandinskyJob(sourcePath: "/a.png"), ctx: ctx, settings: settings(cacheGB: 6))
        #expect(args.suffix(2) == ["--mlx-cache-limit-gb", "6.0"])
    }

    /// -1 would make the runner roll a seed the model doesn't have.
    @Test func theSeedStaysZero() {
        let job = KandinskyJob(sourcePath: "/a.png")
        job.seed = 42
        #expect(job.seed == 0)
    }

    @Test func aPublishedRepoHasItsSize() {
        #expect(KandinskyModel.publishedSizeBytes(repo: "mflux-community/kandinsky-imagesr-2.0-mflux-q8") == 4_400_000_000)
        #expect(KandinskyModel.publishedSizeBytes(repo: "mflux-community/kandinsky-imagesr-2.0-flash-mflux-q4") == 1_400_000_000)
        #expect(KandinskyModel.publishedSizeBytes(repo: "someone/else") == nil)
    }

    // MARK: - Settings

    @Test func aFreshInstallOpensOnSeedVR2() {
        let fresh = settings()
        #expect(fresh.lastUpscaler == .seedvr2)
        #expect(!fresh.kandinskyUseFlash && fresh.kandinskyQuantize == 8)
        #expect(fresh.kandinskyScale == 2 && fresh.kandinskyCreativity == 4)
    }

    @Test func theLastUpscalerAndBothSetsOfChoicesSurviveAReload() {
        let used = settings()
        used.lastUpscaler = .kandinsky
        used.kandinskyUseFlash = true
        used.kandinskyQuantize = 0
        used.kandinskyScale = 1
        used.kandinskyCreativity = 7
        used.seedVR2Scale = 3
        used.seedVR2Softness = 0.4

        let reloaded = AppSettings(stored: used.storedSnapshot())

        #expect(reloaded.lastUpscaler == .kandinsky)
        #expect(reloaded.kandinskyUseFlash && reloaded.kandinskyQuantize == 0)
        #expect(reloaded.kandinskyScale == 1 && reloaded.kandinskyCreativity == 7)
        #expect(reloaded.seedVR2Scale == 3 && reloaded.seedVR2Softness == 0.4)
    }

    @Test func anUnknownLastUpscalerReadsAsSeedVR2() {
        var stored = settings().storedSnapshot()
        stored.lastUpscaler = "something-newer"
        #expect(AppSettings(stored: stored).lastUpscaler == .seedvr2)
        stored.lastUpscaler = ModelFamily.flux.id
        #expect(AppSettings(stored: stored).lastUpscaler == .seedvr2)
    }

    @Test func anUpscaleRunsOnTheServerOnlyWithItsBackendAndAServer() {
        let settings = settings()
        settings.comfyURL = "http://comfy-host:8188"
        settings.comfyBackendEnabled = [ModelFamily.seedvr2.id: true]
        #expect(settings.upscalesOnComfy(.seedvr2) && !settings.upscalesOnComfy(.kandinsky))
        settings.comfyBackendEnabled[ModelFamily.kandinsky.id] = true
        #expect(settings.upscalesOnComfy(.kandinsky))
        settings.comfyURL = " "
        #expect(!settings.upscalesOnComfy(.kandinsky))
    }

    // MARK: - Mixed upscale chains

    /// Runs `body` with an empty folder that is removed afterwards.
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let dir = FakeRuntime.tempDirectory("KandinskyTests")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func replayedPrompt(_ path: String) -> String? {
        guard case let .krea2(meta) = AnySidecar.read(forImageAt: path)?.replayTarget else { return nil }
        return meta.prompt
    }

    /// Each upscaler keeps the original's settings when it takes the other's result.
    @Test func upscalingAnUpscaleKeepsTheOriginalPrompt() throws {
        try withFolder { dir in
            let original = dir.appendingPathComponent("krea2_1.png").path
            MetadataSidecar.write(Krea2Metadata.from(job: Krea2Job(prompt: "a heron")), for: original)

            let kandinsky = dir.appendingPathComponent("kandinsky_1.png").path
            MetadataSidecar.write(KandinskyMetadata.from(job: KandinskyJob(sourcePath: original)), for: kandinsky)
            #expect(replayedPrompt(kandinsky) == "a heron")

            let seedVR2 = dir.appendingPathComponent("seedvr2_1.png").path
            MetadataSidecar.write(SeedVR2Metadata.from(job: SeedVR2Job(sourcePath: kandinsky)), for: seedVR2)
            #expect(replayedPrompt(seedVR2) == "a heron")

            let again = dir.appendingPathComponent("kandinsky_2.png").path
            MetadataSidecar.write(KandinskyMetadata.from(job: KandinskyJob(sourcePath: seedVR2)), for: again)
            #expect(replayedPrompt(again) == "a heron")
        }
    }

    /// The result's own sidecar keeps the prompt once the original is gone.
    @Test func aFinishedUpscaleShowsItsPromptWithoutTheOriginal() throws {
        try withFolder { dir in
            let original = dir.appendingPathComponent("krea2_1.png").path
            MetadataSidecar.write(Krea2Metadata.from(job: Krea2Job(prompt: "a heron")), for: original)
            let kandinsky = KandinskyJob(sourcePath: original)
            kandinsky.outputPath = dir.appendingPathComponent("kandinsky_1.png").path
            let seedVR2 = SeedVR2Job(sourcePath: original)
            seedVR2.outputPath = dir.appendingPathComponent("seedvr2_1.png").path
            try MetadataSidecar.write(KandinskyMetadata.from(job: kandinsky), for: #require(kandinsky.outputPath))
            try MetadataSidecar.write(SeedVR2Metadata.from(job: seedVR2), for: #require(seedVR2.outputPath))
            try FileManager.default.removeItem(atPath: dir.appendingPathComponent("krea2_1.json").path)

            #expect(ImageMetadataInfo(kandinskyJob: kandinsky).prompt == "a heron")
            #expect(ImageMetadataInfo(seedVR2Job: seedVR2).prompt == "a heron")
        }
    }

    @Test func theSidecarRecordsWhatRan() throws {
        try withFolder { dir in
            let path = dir.appendingPathComponent("kandinsky_1.png").path
            let job = KandinskyJob(
                sourcePath: "/in/a.png", scale: 1, creativity: 3, isFlash: true, quantize: 4, board: "Up", width: 640, height: 480
            )
            KandinskyRunnerSpec.writeMetadata(job: job, seed: 0, startedAt: nil, generatedAt: Date(), path: path)
            guard case let .kandinsky(meta) = AnySidecar.read(forImageAt: path) else {
                Issue.record("expected a Kandinsky sidecar")
                return
            }
            #expect(meta.model == "kandinsky-imagesr-2.0-flash" && meta.scale == 1 && meta.creativity == 3)
            #expect(meta.quantize == 4 && meta.board == "Up" && meta.width == 640 && meta.height == 480)
            #expect(AnySidecar.kandinsky(meta).replayTarget == nil)

            let info = ImageMetadataInfo(sidecar: .kandinsky(meta), path: path)
            #expect(info.modelName == "Kandinsky ImageSR Flash 2B")
            #expect(info.prompt == "Upscale 1× · creativity 3")
            #expect(info.seed == nil)
        }
    }
}
