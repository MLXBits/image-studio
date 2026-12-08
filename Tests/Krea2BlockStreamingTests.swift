import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Krea 2's `mflux-for-16gb` block-streaming mode: the fork's flags reach
/// `mflux-generate-krea2`, upstream's `--low-ram` and the MLX cache limit are
/// suppressed, and the job stays on the one-shot CLI like Low RAM does.
@MainActor
struct Krea2BlockStreamingTests {
    private let ctx = JobRunContext(
        seed: 1, outputFile: "/tmp/out.png",
        stepwiseDir: FileManager.default.temporaryDirectory, promptFile: nil, python: nil, baseModelSupported: nil
    )

    private func settings() -> AppSettings {
        let settings = AppSettings()
        settings.suspendPersistence()
        return settings
    }

    private func value(_ flag: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    @Test func passesTheForkFlags() {
        let job = Krea2Job(prompt: "a fox", customModelRepo: "/models/krea2-lowram", blockStreaming: true)
        let args = Krea2RunnerSpec.buildArgs(job: job, ctx: ctx, settings: settings())
        #expect(args.contains("--block-streaming"))
        #expect(value("--base-model", in: args) == "krea-2")
        #expect(value("--model", in: args) == "/models/krea2-lowram")
        #expect(value("--scheduler", in: args) == "euler")
        #expect(value("--steps", in: args) == "4")
    }

    @Test func replacesLowRamAndTheCacheLimit() {
        let settings = settings()
        settings.mlxCacheLimitGB = 4
        let job = Krea2Job(prompt: "a fox", lowRam: true, blockStreaming: true)
        let args = Krea2RunnerSpec.buildArgs(job: job, ctx: ctx, settings: settings)
        #expect(args.contains("--block-streaming"))
        #expect(!args.contains("--low-ram"))
        #expect(!args.contains("--mlx-cache-limit-gb"))
    }

    @Test func defaultJobOmitsTheForkFlags() {
        let args = Krea2RunnerSpec.buildArgs(job: Krea2Job(prompt: "a fox"), ctx: ctx, settings: settings())
        #expect(!args.contains("--block-streaming"))
        #expect(!args.contains("--base-model"))
        #expect(value("--scheduler", in: args) == nil)
    }

    @Test func comfyRouteKeepsThePanelSteps() {
        let settings = settings()
        settings.krea2BlockStreaming = true
        #expect(Krea2RunnerSpec.usesBlockStreaming(settings: settings))
        let key = ModelFamily.krea2.id
        settings.comfyBackendEnabled[key] = true
        settings.comfyURL = "http://127.0.0.1:1"
        settings.comfyUNet[key] = "u.safetensors"
        settings.comfyClip[key] = "c.safetensors"
        settings.comfyVae[key] = "v.safetensors"
        #expect(!Krea2RunnerSpec.usesBlockStreaming(settings: settings))

        let params = Krea2ParamsPanelState()
        params.steps = 7
        #expect(params.makeJob().steps == 7)
    }

    @Test func staysOffTheWarmDriver() {
        let job = Krea2Job(prompt: "a fox", blockStreaming: true)
        #expect(Krea2RunnerSpec.driverRequest(job: job, ctx: ctx, settings: settings()) == nil)
    }

    @Test func timingKeyIsSeparate() {
        #expect(Krea2RunnerSpec.timingLowRam(job: Krea2Job(blockStreaming: true)))
        #expect(!Krea2RunnerSpec.timingLowRam(job: Krea2Job()))
    }

    @Test func survivesPersistence() throws {
        let data = try JSONEncoder().encode(Krea2Job(prompt: "a fox", blockStreaming: true))
        #expect(try JSONDecoder().decode(Krea2Job.self, from: data).blockStreaming)
    }

    @Test func jobsSavedBeforeTheFieldDecodeAsOff() throws {
        let legacy = Data(#"{"id":"\#(UUID().uuidString)","prompt":"a fox"}"#.utf8)
        #expect(try !JSONDecoder().decode(Krea2Job.self, from: legacy).blockStreaming)
    }

    @Test func makeJobPinsFourStepsAndClearsLowRam() {
        let params = Krea2ParamsPanelState()
        params.steps = 12
        params.lowRam = true
        let job = params.makeJob(blockStreaming: true)
        #expect(job.blockStreaming)
        #expect(job.steps == 4)
        #expect(!job.lowRam)
    }

    @Test func sidecarRecordsTheMode() {
        let meta = Krea2Metadata.from(job: Krea2Job(prompt: "a fox", blockStreaming: true))
        #expect(meta.blockStreaming == true)
    }
}
