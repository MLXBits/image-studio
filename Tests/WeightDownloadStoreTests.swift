import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Models window downloads. Each run keeps the level it was started for
/// (#26), outlives its page (#27), and writes only to itself (#43). The tools
/// are `/bin/sh` stand-ins, and both caches are fresh temp folders.
struct WeightDownloadStoreTests {
    /// Counts the processes a store builds, each running `script`.
    private final class FakeTool {
        var launches = 0
        let script: String

        init(_ script: String) {
            self.script = script
        }

        func make(_: HFDownloadSpec, _: URL, _: AppSettings) -> Process {
            launches += 1
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            return process
        }
    }

    /// `exec` so the stop signal reaches `sleep` itself, not a waiting shell.
    private static let longRunning = "echo started; exec sleep 30"

    private func settings() -> AppSettings {
        let settings = AppSettings()
        settings.suspendPersistence()
        let home = FakeRuntime.tempDirectory("WeightDownloadStoreTests")
        settings.hfHome = home.appendingPathComponent("hf").path
        settings.mfluxCacheDir = home.appendingPathComponent("mflux").path
        return settings
    }

    private func store(_ tool: FakeTool) -> WeightDownloadStore {
        WeightDownloadStore { tool.make($0, $1, $2) }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else {
                Issue.record("Timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: - Starting

    /// Every level downloads the mflux-community repo the runner loads — never
    /// the upstream BF16 repo, and never an mflux-save pass (the Krea 2 Q4 that
    /// ran out of memory on a 24 GB Mac converting from BF16).
    @Test(arguments: [
        (FluxModelVariant.krea2, 4, "mflux-community/krea-2-turbo-mflux-q4"),
        (.krea2, 0, "mflux-community/krea-2-turbo-mflux-bf16"),
        (.flux2Klein9B, 8, "mflux-community/flux2-klein-9b-mflux-q8"),
        (.flux2KleinBase4B, 4, "mflux-community/flux-2-klein-base-4b-mflux-q4"),
        (.zimage, 8, "mflux-community/z-image-base-mflux-q8"),
        (.ideogram4, 0, "mflux-community/ideogram-4-mflux-bf16"),
    ])
    func aRunDownloadsThePublishedRepo(model: FluxModelVariant, quantize: Int, repo: String) async throws {
        let store = store(FakeTool("exit 0"))
        store.start(model: model, quantize: quantize, settings: settings())
        let run = try #require(store.runs[.weights(model, quantize: quantize)])
        #expect(run.repo == repo)
        try await waitUntil { run.phase == .done }
    }

    @Test func aCustomModelHasNothingToDownload() {
        let tool = FakeTool("exit 0")
        let store = store(tool)
        store.start(model: .custom, quantize: 4, settings: settings())
        #expect(store.runs[.weights(.custom, quantize: 4)] == nil)
        #expect(tool.launches == 0)
    }

    // MARK: - Progress (#26)

    @Test func aDownloadMeasuresItsOwnRepo() {
        let hub = FakeRuntime.tempDirectory("WeightDownloadStoreTests").appendingPathComponent("hub")
        let run = WeightDownloadStore.Run(
            target: .weights(.krea2, quantize: 4),
            spec: HFDownloadSpec(repo: "mflux-community/krea-2-turbo-mflux-q4", revision: nil, include: []),
            totalBytes: 15_800_000_000,
            hubDir: hub
        )
        #expect(run.folder.lastPathComponent
            == "models--mflux-community--krea-2-turbo-mflux-q4")
    }

    /// The catalog's sizes are the Hub's, in decimal gigabytes, so a finished
    /// download's bytes reach the total (HIG-W5-01).
    @Test func aWeightsRunHeadsForTheCatalogSizeInBytes() throws {
        let store = store(FakeTool("exit 0"))
        store.start(model: .krea2, quantize: 4, settings: settings())
        let run = try #require(store.runs[.weights(.krea2, quantize: 4)])
        #expect(run.totalBytes == 15_800_000_000)
    }

    /// SeedVR2's size isn't in the catalog, so the Hub is asked while it downloads.
    @Test func aRunWithoutASizeLooksItUp() async throws {
        var asked: [HFDownloadSpec] = []
        let store = WeightDownloadStore(makeProcess: FakeTool("exit 0").make) { spec, _ in
            asked.append(spec)
            return 7_000_000_000
        }
        let spec = HFDownloadSpec(repo: "numz/SeedVR2_comfyUI", revision: nil, include: ["seedvr2_ema_3b*"])
        store.start(.seedVR2(is7B: false), spec: spec, totalBytes: nil, settings: settings())
        let run = try #require(store.runs[.seedVR2(is7B: false)])
        try await waitUntil { run.totalBytes != nil }
        #expect(run.totalBytes == 7_000_000_000)
        #expect(asked == [spec])
    }

    /// SeedVR2's sizes share a repo: a run counts only what the folder gains
    /// after the abandoned partials are swept, so neither the other size's
    /// files nor a swept partial count as this run's.
    @Test func aRunOfSomeFilesCountsFromWhatTheFolderHeldBeforeIt() async throws {
        let s = settings()
        let spec = HFDownloadSpec(repo: "numz/SeedVR2_comfyUI", revision: nil, include: ["seedvr2_ema_3b*"])
        let blobs = ModelDownloadStore.cacheFolder(repo: spec.repo, hubDir: s.hfHubDir).appendingPathComponent("blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try Data(count: 700).write(to: blobs.appendingPathComponent("seven-b"))
        try Data(count: 200).write(to: blobs.appendingPathComponent("etag.x.incomplete"))

        let store = WeightDownloadStore(makeProcess: FakeTool(Self.longRunning).make) { _, _ in nil }
        store.start(.seedVR2(is7B: false), spec: spec, totalBytes: 6_800_000_000, settings: s)
        let run = try #require(store.runs[.seedVR2(is7B: false)])
        try await waitUntil { run.log.contains("started") }
        #expect(run.baselineBytes == 700)
        #expect(WeightDownloadStore.meter(for: run).bytes() == 0)

        store.cancel(.seedVR2(is7B: false))
        try await waitUntil { store.runs[.seedVR2(is7B: false)] == nil }
    }

    // MARK: - Deleting

    /// A repo's blobs link into hub/blobs/, the cache-wide shared store, so
    /// deleting the repo folder by hand left the weights behind for the next
    /// download to relink. `hf cache rm` sweeps them.
    @Test func removeArgsForARepoNameTheRepoAndHubDir() {
        let hub = URL(fileURLWithPath: "/tmp/hub")
        #expect(WeightDownloadStore.removeArgs(repo: "numz/SeedVR2_comfyUI", hubDir: hub)
            == ["cache", "rm", "model/numz/SeedVR2_comfyUI", "--yes", "--cache-dir", "/tmp/hub"])
    }

    @Test func removeFileArgsNameEachFileAsAnHfURI() {
        let hub = URL(fileURLWithPath: "/tmp/hub")
        #expect(WeightDownloadStore.removeFileArgs(repo: "numz/SeedVR2_comfyUI", paths: ["a.safetensors", "b.safetensors"], hubDir: hub)
            == [
                "cache", "rm", "hf://models/numz/SeedVR2_comfyUI/a.safetensors",
                "hf://models/numz/SeedVR2_comfyUI/b.safetensors", "--yes", "--cache-dir", "/tmp/hub",
            ])
    }

    /// SeedVR2's sizes share a repo and its VAE: removing one keeps what the
    /// other, still on disk, needs; removing the last takes the whole repo.
    @Test func removingOneSeedVR2SizeKeepsWhatTheOtherShares() {
        let repo = "numz/SeedVR2_comfyUI"
        let threeB = HFDownloadSpec(repo: repo, revision: nil, include: ["seedvr2_ema_3b_fp16.safetensors", "ema_vae_fp16.safetensors"])
        let sevenB = HFDownloadSpec(repo: repo, revision: nil, include: ["seedvr2_ema_7b_fp16.safetensors", "ema_vae_fp16.safetensors"])
        #expect(WeightDownloadStore.filesToRemove(sevenB, keeping: threeB) == ["seedvr2_ema_7b_fp16.safetensors"])
        #expect(WeightDownloadStore.filesToRemove(sevenB, keeping: nil) == nil)
        let elsewhere = HFDownloadSpec(repo: "org/other", revision: nil, include: ["ema_vae_fp16.safetensors"])
        #expect(WeightDownloadStore.filesToRemove(sevenB, keeping: elsewhere) == nil)
    }

    // MARK: - Runs

    @Test func aFailedRunKeepsTheLevelItWasStartedFor() async throws {
        let tool = FakeTool("exit 3")
        let store = store(tool)
        store.start(model: .flux2Klein9B, quantize: 4, settings: settings())
        try await waitUntil { store.runs[.weights(.flux2Klein9B, quantize: 4)]?.phase != .running }
        let run = try #require(store.runs[.weights(.flux2Klein9B, quantize: 4)])
        #expect(run.target == .weights(.flux2Klein9B, quantize: 4))
        #expect(run.phase == .failed("hf exited with status 3. Check the log below."))
    }

    @Test func aFinishedDownloadReportsAndBumpsTheRevision() async throws {
        let store = store(FakeTool("exit 0"))
        let revision = store.revision
        store.start(model: .ideogram4, quantize: 4, settings: settings())
        try await waitUntil { store.runs[.weights(.ideogram4, quantize: 4)]?.phase == .done }
        #expect(store.runs[.weights(.ideogram4, quantize: 4)]?.log.hasSuffix("✓ Cached mflux-community/ideogram-4-mflux-q4.") == true)
        #expect(store.revision != revision)
    }

    /// #27: leaving the page dismisses only a finished run.
    @Test func leavingAPageKeepsItsDownloadRunning() async throws {
        let store = store(FakeTool(Self.longRunning))
        store.start(model: .ideogram4, quantize: 4, settings: settings())
        try await waitUntil { store.runs[.weights(.ideogram4, quantize: 4)]?.log.contains("started") == true }

        store.dismiss(.weights(.ideogram4, quantize: 4))
        #expect(store.runs[.weights(.ideogram4, quantize: 4)]?.phase == .running)

        store.cancel(.weights(.ideogram4, quantize: 4))
        try await waitUntil { store.runs[.weights(.ideogram4, quantize: 4)] == nil }
    }

    /// #27, #43: cancelling one model's download leaves another's alone.
    @Test func downloadsOfTwoModelsAreIndependent() async throws {
        let store = store(FakeTool(Self.longRunning))
        let s = settings()
        store.start(model: .ideogram4, quantize: 4, settings: s)
        store.start(model: .flux2Klein9B, quantize: 8, settings: s)
        try await waitUntil {
            store.runs[.weights(.ideogram4, quantize: 4)]?.log.contains("started") == true
                && store.runs[.weights(.flux2Klein9B, quantize: 8)]?.log.contains("started") == true
        }

        store.cancel(.weights(.ideogram4, quantize: 4))
        try await waitUntil { store.runs[.weights(.ideogram4, quantize: 4)] == nil }
        #expect(store.runs[.weights(.flux2Klein9B, quantize: 8)]?.phase == .running)

        store.cancel(.weights(.flux2Klein9B, quantize: 8))
        try await waitUntil { store.runs[.weights(.flux2Klein9B, quantize: 8)] == nil }
    }

    /// #43: a run cancelled before its process exists never launches one.
    @Test func cancellingBeforeLaunchLaunchesNothing() async throws {
        let tool = FakeTool(Self.longRunning)
        let store = store(tool)
        store.start(model: .ideogram4, quantize: 4, settings: settings())
        store.cancel(.weights(.ideogram4, quantize: 4))
        try await waitUntil { store.runs[.weights(.ideogram4, quantize: 4)] == nil }
        #expect(tool.launches == 0)
    }

    @Test func aTargetThatIsDownloadingIsntStartedTwice() async throws {
        let tool = FakeTool(Self.longRunning)
        let store = store(tool)
        let s = settings()
        store.start(model: .ideogram4, quantize: 4, settings: s)
        try await waitUntil { store.runs[.weights(.ideogram4, quantize: 4)]?.log.contains("started") == true }
        store.start(model: .ideogram4, quantize: 4, settings: s)
        #expect(tool.launches == 1)

        store.cancel(.weights(.ideogram4, quantize: 4))
        try await waitUntil { store.runs[.weights(.ideogram4, quantize: 4)] == nil }
    }

    // MARK: - Per-target runs

    @Test func twoQuantsOfOneModelRunSideBySide() async throws {
        let tool = FakeTool(Self.longRunning)
        let store = store(tool)
        let s = settings()
        store.start(model: .krea2, quantize: 8, settings: s)
        store.start(model: .krea2, quantize: 4, settings: s)
        try await waitUntil {
            store.runs[.weights(.krea2, quantize: 8)]?.log.contains("started") == true
                && store.runs[.weights(.krea2, quantize: 4)]?.log.contains("started") == true
        }
        #expect(store.runs[.weights(.krea2, quantize: 8)]?.phase == .running)
        #expect(store.runs[.weights(.krea2, quantize: 4)]?.phase == .running)
        #expect(tool.launches == 2)

        store.cancel(.weights(.krea2, quantize: 8))
        store.cancel(.weights(.krea2, quantize: 4))
        try await waitUntil { store.runs.isEmpty }
    }

    @Test func dismissFinishedKeepsRunningRuns() async throws {
        let s = settings()
        let done = FakeTool("exit 0")
        let long = FakeTool(Self.longRunning)
        let store = WeightDownloadStore { spec, hubDir, settings in
            spec.repo.hasSuffix("q8") ? done.make(spec, hubDir, settings) : long.make(spec, hubDir, settings)
        }
        store.start(model: .krea2, quantize: 8, settings: s)
        try await waitUntil { store.runs[.weights(.krea2, quantize: 8)]?.phase == .done }
        store.start(model: .krea2, quantize: 4, settings: s)
        try await waitUntil { store.runs[.weights(.krea2, quantize: 4)]?.log.contains("started") == true }
        // ⌘Q asks about the running one only (HIG-W1-08).
        #expect(store.runningCount == 1)

        store.dismissFinished()
        #expect(Set(store.runs.keys) == [.weights(.krea2, quantize: 4)])

        store.cancel(.weights(.krea2, quantize: 4))
        try await waitUntil { store.runs.isEmpty }
    }

    /// A download that failed while another row was shown keeps its message until its own row is left.
    @Test func leavingAnUpscalersRowKeepsTheOtherUpscalersFailure() async throws {
        let store = store(FakeTool("exit 1"))
        let spec = HFDownloadSpec(repo: "org/repo", revision: nil, include: [])
        let seedVR2 = DownloadTarget.seedVR2(is7B: true)
        let kandinsky = DownloadTarget.kandinsky(KandinskyModel(isFlash: false), quantize: 8)
        for target in [seedVR2, kandinsky] {
            store.start(target, spec: spec, totalBytes: 1, settings: settings())
        }
        try await waitUntil { store.runningCount == 0 }
        store.dismissFinished(upscaler: .kandinsky)
        #expect(Set(store.runs.keys) == [seedVR2])
    }

    /// The cache folder is the run's, so hf writes where its meter looks.
    @Test func downloadArgsCarryCacheDirRevisionAndIncludes() {
        let hub = URL(fileURLWithPath: "/tmp/hub")
        let spec = HFDownloadSpec(repo: "numz/SeedVR2_comfyUI", revision: "abc", include: ["a.safetensors", "b.safetensors"])
        #expect(WeightDownloadStore.downloadArgs(spec, hubDir: hub) == [
            "download", "numz/SeedVR2_comfyUI", "--cache-dir", "/tmp/hub", "--revision", "abc",
            "--include", "a.safetensors", "--include", "b.safetensors",
        ])
        #expect(WeightDownloadStore.downloadArgs(HFDownloadSpec(repo: "r/x", revision: nil, include: []), hubDir: hub)
            == ["download", "r/x", "--cache-dir", "/tmp/hub"])
    }
}
