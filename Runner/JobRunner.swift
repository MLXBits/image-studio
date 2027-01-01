// swiftlint:disable file_length
import Foundation

// MARK: - Protocols

/// The common surface of the per-family job classes (``FluxJob``, ``Ideogram4Job``,
/// ``Krea2Job``) that the shared ``JobRunner`` engine drives. Family-specific inputs
/// (prompt, preset, LoRAs, …) stay on the concrete class and are consumed by that
/// family's ``JobRunnerSpec``.
@MainActor
protocol GeneratedJob: AnyObject, Identifiable {
    var id: UUID { get }
    var status: JobStatus { get set }
    var log: String { get set }
    var currentStep: Int { get set }
    var totalSteps: Int { get set }
    var seed: Int { get set }
    /// Batch seeds. The runner trims it to the seeds that landed, so `expandBatchJob` zips each with its own path.
    var seeds: [Int] { get set }
    var resolvedSeed: Int? { get set }
    var quantize: Int { get }
    var board: String { get }
    var width: Int { get }
    var height: Int { get }
    var outputPath: String? { get set }
    var outputPaths: [String] { get set }
    var outputThumbnails: [Data] { get set }
    var thumbnailData: Data? { get set }
    var completedSeedsInBatch: Int { get set }
    var latestStepwisePath: String? { get set }
    var statusLine: String { get set }
    var stepTiming: String? { get set }
    var isDenoising: Bool { get set }
    var createdAt: Date { get }
    var startedAt: Date? { get set }
    var completedAt: Date? { get set }
}

/// The queue-store surface the runner drives (``JobStore``, ``Ideogram4JobStore``,
/// ``Krea2JobStore``).
@MainActor
protocol GenerationJobStore: AnyObject {
    associatedtype Job: GeneratedJob
    var pendingJobs: [Job] { get }
    var isRunning: Bool { get set }
    func expandBatchJob(_ batchJob: Job)
    func save()
}

/// Everything that differs between the model families. The shared ``JobRunner``
/// engine owns process lifecycle, log/progress streaming, batch polling and
/// reconciliation, timing capture, and queue draining; a spec supplies only the
/// family-specific pieces. Adding a family means writing a spec, not a runner.
@MainActor
protocol JobRunnerSpec {
    associatedtype Job: GeneratedJob
    associatedtype Store: GenerationJobStore where Store.Job == Job

    /// Cross-family run gate identity (see ``GenerationCoordinator``).
    static var family: ModelFamily { get }
    /// Subdirectory of the app cache dir that receives stepwise preview frames.
    static var stepwiseSubdir: String { get }
    /// Output filename stem: `{prefix}_{timestamp}_{seed}.png`.
    static var outputPrefix: String { get }
    /// Stage-marker text inserted into the log when the first denoise step appears.
    static var encodingLabel: String { get }
    /// What the job says from its launch until its step bar appears. Default: "Loading model".
    static var launchLabel: String { get }

    /// The preview pane's state while it shows `job`.
    static func preview(_ job: Job) -> PreviewState
    /// The tool that generates `job`, run through ``Toolchain``.
    static func tool(job: Job) -> PythonTool
    /// Local files and folders the job reads (LoRAs, a local model folder,
    /// source images). FileAccess holds them open while it runs (spec §4).
    /// Repo IDs and empty fields are left out.
    static func accessPaths(job: Job) -> [String]
    /// Optional auxiliary prompt file written before launch and deleted after the run
    /// (Ideogram 4 structured captions). Default: none.
    static func makePromptFile(job: Job) -> URL?
    static func buildArgs(job: Job, ctx: JobRunContext, settings: AppSettings) -> [String]
    /// Awaited just before ``buildArgs(job:ctx:settings:)`` on the one-shot CLI path, for work that
    /// must not run on the main actor there (Flux awaits its `--base-model` probe), keyed on the
    /// interpreter captured at run start (`python`) so the probe and the flag it gates key off the
    /// same interpreter. Returns the capability answer (Flux's base-model support), stored on the
    /// context so the builder uses the awaited result rather than re-reading a cache that may have
    /// been invalidated while the probe ran. Default: nil (no capability probe).
    static func prepareArgs(job: Job, settings: AppSettings, python: String?) async -> Bool?
    /// Whether a tqdm total belongs to this job's denoise loop (rejects other bars,
    /// e.g. weight-download progress).
    static func acceptsProgressTotal(_ total: Int, job: Job) -> Bool
    /// Model key for the learned-timing store (see ``TimingStore``).
    static func timingModelKey(job: Job) -> String
    static func timingLowRam(job: Job) -> Bool
    /// Writes the metadata sidecar for one finished image.
    static func writeMetadata(job: Job, seed: Int, startedAt: Date?, generatedAt: Date, path: String)
    /// Warm-driver request when the job is eligible for the persistent driver
    /// (see ``MfluxDriverController``), or nil to always use the CLI
    /// subprocess. Default: nil (family not supported by the driver).
    static func driverRequest(job: Job, ctx: JobRunContext, settings: AppSettings) -> DriverGenerateRequest?
    /// The job's remote graph once the family's backend segment is set to ComfyUI (the runner checks that and the URL first),
    /// or nil to run locally — no remote builder for this family, or its server config is incomplete. Throws when the remote
    /// route can't be prepared (e.g. the source upload fails), failing the job rather than silently running it locally.
    /// Default: nil.
    static func comfyGraph(job: Job, settings: AppSettings, client: ComfyUIClient) async throws -> ComfyGraph?
    /// Called once the runner settles on local execution, which settings changed while the job was queued can
    /// cause. Clears what only the remote route honours, so the sidecar records what ran. Default: nothing.
    static func willRunLocally(job: Job)
}

extension JobRunnerSpec {
    static var launchLabel: String {
        "Loading model"
    }

    static func makePromptFile(job _: Job) -> URL? {
        nil
    }

    static func driverRequest(job _: Job, ctx _: JobRunContext, settings _: AppSettings) -> DriverGenerateRequest? {
        nil
    }

    static func comfyGraph(job _: Job, settings _: AppSettings, client _: ComfyUIClient) async throws -> ComfyGraph? {
        nil
    }

    static func prepareArgs(job _: Job, settings _: AppSettings, python _: String?) async -> Bool? {
        nil
    }

    static func willRunLocally(job _: Job) {}
}

/// A job's remote ComfyUI workflow, prepared once per job and rendered per seed.
struct ComfyGraph {
    /// Node count of the rendered graph, for "Node X of N" progress.
    let totalNodes: Int
    /// Denoise steps, reported as a full bar on completion.
    let totalSteps: Int
    /// The `/prompt` graph for one seed.
    let build: (_ seed: Int) -> Any
}

extension ComfyGraph {
    /// A graph rendered once, with only the param map's `seed` target swapped per seed.
    static func seeded(_ base: [String: Any], map: ComfyParamMap, totalSteps: Int) -> Self {
        Self(totalNodes: base.count, totalSteps: totalSteps) { seed in
            var graph = base
            if let target = map.params["seed"] {
                comfySetInput(&graph, node: target.node, input: target.input, value: seed)
            }
            return graph
        }
    }
}

/// Per-run values handed to ``JobRunnerSpec/buildArgs(job:ctx:settings:)``.
struct JobRunContext {
    let seed: Int
    let outputFile: String
    let stepwiseDir: URL
    /// Auxiliary prompt file from ``JobRunnerSpec/makePromptFile(job:)``, if any.
    let promptFile: URL?
    /// The mflux interpreter captured when the run started, so command selection,
    /// the `--base-model` probe, and the flag all key off the same one even if the
    /// Custom Python changes while the job is in flight. Defaults to nil for tests.
    let python: String?
    /// The base-model probe answer captured by ``JobRunnerSpec/prepareArgs(job:settings:python:)``,
    /// so ``JobRunnerSpec/buildArgs(job:ctx:settings:)`` uses the answer the run awaited rather than
    /// re-reading a cache that may have been invalidated while the probe was in flight.
    var baseModelSupported: Bool?
}

// MARK: - JobRunner

/// Executes image generation jobs by driving a family's `mflux` CLI subprocess.
///
/// The engine picks pending jobs from the family's store one at a time, spawns the
/// process, streams its output into the job's log, updates progress as the run
/// advances, and reconciles batch output against the filesystem on completion.
/// Call ``runNext(in:settings:coordinator:timing:)`` after each job completes to
/// drive the queue forward. Cancel the active job via ``cancel()``.
///
/// One specialization exists per model family (``FluxJobRunner``,
/// ``Ideogram4JobRunner``, ``Krea2JobRunner``); the ``JobRunnerSpec`` supplies the
/// family-specific behavior.
@Observable
@MainActor
final class JobRunner<Spec: JobRunnerSpec> {
    typealias Job = Spec.Job

    /// Per-driver-run state shared between the event handler and finalization.
    /// A class so the escaping event closure can mutate it.
    final class DriverRunProgress {
        var loadEnd: Date?
        var denoiseEnd: Date?
        var lastImageAt: Date?
        private(set) var landed: [(seed: Int, path: String)] = []
        /// Paths the driver reported but that hold no complete PNG (a failed save).
        var missing: [String] = []

        /// Records a landed image; false when the seed had already landed. The driver
        /// retries a failed request from a cold start, re-sending every seed's image,
        /// and a duplicate here would shift the seed↔path pairing `expandBatchJob` zips.
        func land(seed: Int, path: String) -> Bool {
            missing.removeAll { $0 == path }
            if let i = landed.firstIndex(where: { $0.seed == seed }) {
                landed[i] = (seed: seed, path: path)
                return false
            }
            landed.append((seed: seed, path: path))
            return true
        }
    }

    /// A resolved remote target when this job's family is pointed at a ComfyUI server (non-empty URL + required model files), else nil.
    private struct ComfyTarget {
        let client: ComfyUIClient
        let graph: ComfyGraph
    }

    private static var cacheBase: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("com.mlxbits.image-studio/\(Spec.stepwiseSubdir)", isDirectory: true)
    }

    private(set) var activeJob: Job?
    /// The model's weights coming down while a run loads it, or nil
    /// (HIG-W5-02). mflux fetches a repo it doesn't have before loading it,
    /// and the parser drops download bars, so the preview reads this instead.
    private(set) var weightFetch: DownloadProgress?
    /// The latest image a run saved. ContentView rescans the gallery when it
    /// changes, and selects the run's first image.
    private(set) var landing: Landing?
    /// Warm-model driver for this family, or nil to always use the CLI
    /// subprocess. ``FamilyRegistry`` sets it at startup for every generative family.
    var driver: MfluxDriverController?
    /// Called with the images each completed job saved.
    var onImagesLanded: ((Int) -> Void)?
    /// Called when a job completes or fails. Not called for a cancel.
    var onJobFinished: ((JobFinish) -> Void)?
    /// True while a cooperative cancel is pending, so Stop can offer to force
    /// one through. The driver is shared across families, but only the running
    /// one has `driverJobActive` set, so this stays scoped to this runner. A CLI
    /// run counts too: mflux finishes its step on SIGTERM before it exits.
    var isStopping: Bool {
        if comfyClient != nil {
            return comfyStopRequested
        }
        guard !driverJobActive else {
            return driver?.isStopping ?? false
        }
        return stoppedProcess != nil && stoppedProcess === currentProcess
    }

    private var runTask: Task<Void, Never>?
    private var currentProcess: Process?
    /// The process ``cancel()`` stopped while it was still running. A failed
    /// exit is a cancel only for that process; any other crashed (#32).
    private var stoppedProcess: Process?
    private var driverJobActive = false
    /// Client of the active remote ComfyUI run — non-nil only while ``runViaComfyUI(_:)`` is executing. Stop routes through it because
    /// there is no local process to signal; the server must be asked (via /interrupt) and our own task made to observe cancellation.
    private var comfyClient: ComfyUIClient?
    /// Stop asked the ComfyUI server to interrupt the running prompt.
    private var comfyStopRequested = false
    private let stepwiseWatcher = StepwiseWatcher()
    private var batchPollingTask: Task<Void, Never>?
    /// Polls the model's cache folder for ``weightFetch``.
    @ObservationIgnored private var weightWatch: Task<Void, Never>?
    /// A repo's size from the Hub, when the catalog doesn't list it.
    @ObservationIgnored private var weightFetchTotal: (repo: String, bytes: Int64)?
    /// Counts runs, for ``Landing/run``.
    @ObservationIgnored private var runCount = 0
    /// The images the current run has landed, so the end-of-run reconcile
    /// doesn't land an image the poller or the driver already reported.
    @ObservationIgnored private var landedThisRun: Set<String> = []
    /// The images the current run has written a sidecar for and started embedding, so the
    /// end-of-run reconcile records only the ones still missing their embed.
    @ObservationIgnored private var recordedThisRun: Set<String> = []
    /// Whether the current run's images carry the generation settings, read once from
    /// ``AppSettings/embedGenerationSettings`` when the run starts.
    @ObservationIgnored private var embedsSettings = true

    // MARK: - Public

    func runNext(in store: Spec.Store, settings: AppSettings, coordinator: GenerationCoordinator, timing: TimingStore) {
        guard runTask == nil else { return }
        // The lowest pending row runs next. New jobs join at the top, so this is
        // first in, first out — a second batch doesn't preempt the first (which
        // would thrash the warm model, re-fusing LoRAs at each batch boundary) —
        // and dragging a row in the queue drawer changes when it runs.
        guard let job = store.pendingJobs.last else {
            coordinator.release(Spec.family)
            return
        }
        // Another family is mid-run: leave the job pending. ContentView pumps it once the
        // active family drains (so only one mflux process runs at a time — OOM guard).
        guard coordinator.tryAcquire(Spec.family) else { return }
        store.isRunning = true
        runTask = Task { [weak self] in
            guard let self else { return }
            await run(job, settings: settings, timing: timing)
            runTask = nil
            if !job.seeds.isEmpty, case .completed = job.status {
                store.expandBatchJob(job)
            }
            store.isRunning = false
            store.save()
            runNext(in: store, settings: settings, coordinator: coordinator, timing: timing)
        }
    }

    func cancel() {
        if let client = comfyClient {
            // Remote run: nothing local to kill. Ask the server to stop whatever prompt is executing (cooperative — an in-flight step
            // finishes), and drop our task so its poll loop sees Task.isCancelled on the next check. Seeds that already landed stay in the
            // gallery, same as a local cancel leaving partial output on disk.
            Task { await client.interrupt() }
            runTask?.cancel()
            comfyStopRequested = true
            activeJob?.statusLine = "Stopping…"
            return
        }
        guard driverJobActive else {
            // A process that already exited (a crash still being read out) isn't stopped by this.
            if let process = currentProcess, process.isRunning {
                if stoppedProcess === process {
                    // Second press. Once a model is loaded, mflux catches SIGTERM to stop at a
                    // step boundary, and some versions ignore a repeat. SIGKILL always gets out.
                    kill(process.processIdentifier, SIGKILL)
                } else {
                    stoppedProcess = process
                    process.terminate()
                    activeJob?.statusLine = "Stopping…"
                }
            } else if let runTask {
                // Between steps (e.g. warm-driver startup): run() checks this at its next await (#81).
                runTask.cancel()
                activeJob?.statusLine = "Stopping…"
            }
            return
        }
        // Cooperative while the driver is mid-denoise: it aborts at the next
        // step and the warm model survives. Everywhere else — and on a second
        // press — it falls back to a hard kill (see MfluxDriverController).
        if driver?.cancel() == true {
            activeJob?.statusLine = "Stopping…"
        }
    }

    // MARK: - Private execution

    // Intentionally long until the CLI subprocess is replaced with pure-Python
    // calls, at which point this method gets split up.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func run(_ job: Job, settings: AppSettings, timing: TimingStore) async {
        activeJob = job
        runCount += 1
        landedThisRun = []
        recordedThisRun = []
        embedsSettings = settings.embedGenerationSettings
        stoppedProcess = nil
        job.status = .running
        job.startedAt = Date()
        job.log = ""
        job.currentStep = 0

        let stepDir = Self.cacheBase.appendingPathComponent(job.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: stepDir, withIntermediateDirectories: true)
        stepwiseWatcher.start(dir: stepDir) { [weak job] latest in
            guard let job, latest != job.latestStepwisePath else { return }
            job.latestStepwisePath = latest
        }

        // Never create the library root here: a folder on an unplugged drive
        // would be recreated on the boot disk under /Volumes.
        if let reason = settings.libraryStatus.jobFailureReason(path: settings.outputDir) {
            finishJob(job, status: .failed(reason), stepDir: stepDir)
            return
        }
        // LoRA files, a local model and source images, held for the whole run
        // (spec §4). A LoRA picked from anywhere fails here, by name, if its
        // grant is gone.
        let access: FileAccessLease
        do {
            access = try settings.fileAccess.beginAccess(to: Spec.accessPaths(job: job))
        } catch {
            finishJob(job, status: .failed(error.localizedDescription), stepDir: stepDir)
            return
        }
        defer { access.end() }
        let isMultiSeed = !job.seeds.isEmpty
        let effectiveSeed: Int
        if isMultiSeed {
            effectiveSeed = job.seeds[0]
        } else {
            effectiveSeed = job.seed >= 0 ? job.seed : Int(UInt32.random(in: 0 ..< UInt32.max))
            job.resolvedSeed = effectiveSeed
        }
        // The folder field checks names as people type, but a replayed sidecar can
        // carry any board, so the path is checked here too before it's built.
        if let problem = BoardName.problem(job.board) {
            finishJob(job, status: .failed("Folder \"\(job.board)\": \(problem)"), stepDir: stepDir)
            return
        }
        guard let outputTemplate = buildOutputPath(job: job, settings: settings, seed: effectiveSeed) else {
            finishJob(job, status: .failed("Could not create output directory"), stepDir: stepDir)
            return
        }

        let promptFile = Spec.makePromptFile(job: job)
        defer { promptFile.flatMap { try? FileManager.default.removeItem(at: $0) } }

        // Capture the mflux interpreter once so the command, the `--base-model` probe, and the
        // flag key off the same one even if the Custom Python changes while the job is in flight.
        let python = try? settings.toolchain.mfluxInterpreter()
        var ctx = JobRunContext(
            seed: effectiveSeed, outputFile: outputTemplate,
            stepwiseDir: stepDir, promptFile: promptFile, python: python, baseModelSupported: nil
        )

        // Remote-ComfyUI path: if this job's family is pointed at a ComfyUI server and its spec can build the graph, generate there
        // and fetch results back. Resolved before the local binary check and save pass, neither of which a remote run needs.
        let target: ComfyTarget?
        do {
            target = try await makeComfyTarget(job: job, settings: settings)
        } catch {
            // Stop mid-upload surfaces as a cancelled URLSession request, not a CancellationError.
            if error is CancellationError || Task.isCancelled {
                finishJob(job, status: .cancelled, stepDir: stepDir)
                return
            }
            logComfyFailure(error, job: job)
            finishJob(job, status: .failed(error.localizedDescription), stepDir: stepDir)
            return
        }
        if let target {
            await runViaComfyUI(target, job: job, ctx: ctx, stepDir: stepDir)
            return
        }
        Spec.willRunLocally(job: job)

        let tool = Spec.tool(job: job)
        let command: ToolCommand
        do {
            var cmd = try settings.toolchain.command(tool)
            // The mflux tool runs on the interpreter captured above (ctx.python), not a re-read
            // of the settings: a Custom Python changed while the job queued can't split the
            // command from the base-model probe and flag that key off the same interpreter.
            if tool.isMflux, let python = ctx.python {
                cmd = ToolCommand(executable: python, arguments: cmd.arguments)
            }
            command = cmd
        } catch {
            settings.refreshToolchain() // so the banner shows what went missing
            finishJob(job, status: .failed(error.localizedDescription), stepDir: stepDir)
            return
        }
        // A Custom Python has only the launchers its mflux installed. Edit mode and
        // the upscalers aren't gated by availableModels, so say which one is missing here
        // rather than let run_tool exit 127 with "no installed tool".
        guard settings.toolchain.hasTool(tool) else {
            let message = String(
                localized: """
                The Custom Python's mflux has no \(tool.rawValue). Update mflux there, or use the bundled \
                Python (\(SettingsPath.text(.advanced))).
                """,
                comment: "Run error: the Custom Python lacks a tool. The arguments are the tool's name and a Settings path."
            )
            job.log += "⚠️  \(message)\n"
            finishJob(job, status: .failed(message), stepDir: stepDir)
            return
        }
        if command.executable != settings.toolchain.bundledPython {
            job.log += "▸ Python: \(command.executable)\n"
        }

        // Warm-driver path: eligible jobs go to the persistent driver; any
        // startup failure falls through to the one-shot CLI below.
        if settings.keepModelWarm {
            if let driver, let request = Spec.driverRequest(job: job, ctx: ctx, settings: settings) {
                let driverReady = await driver.ensureRunning()
                // Startup can take up to 90 s and ignores cancellation, so honour a Stop pressed during it.
                if Task.isCancelled {
                    finishJob(job, status: .cancelled, stepDir: stepDir)
                    return
                }
                if driverReady {
                    if driver.loadedFingerprint != request.fingerprint {
                        watchWeightFetch(model: request.model, job: job, settings: settings)
                    }
                    await runViaDriver(driver, request: request, job: job, stepDir: stepDir, timing: timing)
                    return
                }
                job.log += "⚠️  Warm driver unavailable — falling back to one-shot CLI.\n"
            } else {
                // Say why, so a one-shot run with Keep model warm on isn't a mystery.
                job.log += driver == nil
                    ? "⚠️  No warm driver attached for \(Spec.family.displayName) — running one-shot.\n"
                    : "▸ This job isn't eligible for the warm driver — running one-shot.\n"
            }
        }

        // Capture the awaited answer on the context so buildArgs uses it directly, not a
        // cache that a probe reset during the wait may have invalidated.
        ctx.baseModelSupported = await Spec.prepareArgs(job: job, settings: settings, python: ctx.python)
        let embeddingOptOut = await MfluxProbes.embeddingOptOut(python: ctx.python)
        // cancel() may have cancelled runTask during an earlier await that ignores it (e.g. a save's output tail).
        if Task.isCancelled {
            finishJob(job, status: .cancelled, stepDir: stepDir)
            return
        }

        let args = RunnerSupport.withoutMfluxEmbedding(
            Spec.buildArgs(job: job, ctx: ctx, settings: settings), optOut: embeddingOptOut
        )
        if let model = RunnerSupport.modelArgument(args) {
            watchWeightFetch(model: model, job: job, settings: settings)
        }
        job.log += RunnerSupport.commandLine(tool: tool.rawValue, args: args) + "\n\n"

        let process = Process()
        process.executableURL = command.executableURL
        process.arguments = command.arguments + args
        process.environment = settings.buildEnvironment(interpreter: command.executable)

        currentProcess = process
        let stream = RunnerSupport.outputStream(for: process)

        // Pre-compute expected output paths for multi-seed so we can poll as each lands.
        let batchPaths: [(seed: Int, path: String)] = isMultiSeed
            ? RunnerSupport.expandedPaths(from: outputTemplate, seeds: job.seeds)
            : []
        // An mflux with no opt-out embeds its own metadata into each image in place, after the
        // PNG is already whole, so an embed started when the poller sees it could be written
        // over. Its images are recorded once the run exits, by the reconcile below.
        if isMultiSeed, embeddingOptOut != nil {
            startBatchPoller(job: job, paths: batchPaths)
        }

        let jobStartTime = Date()
        job.log += "▸ \(Spec.launchLabel)...\n"
        job.statusLine = "\(Spec.launchLabel)…"

        do { try process.run() } catch {
            finishJob(job, status: .failed(error.localizedDescription), stepDir: stepDir)
            return
        }

        var seenFirstStep = false
        var seenLastStep = false
        var loadEndTime: Date?
        var denoiseEndTime: Date?

        for await chunk in stream {
            job.log = RunnerSupport.appendLog(chunk, to: job.log, stepwiseDir: stepDir.path)
            if let progress = JobProgressParser.parseStep(from: RunnerSupport.logTail(job.log)),
               Spec.acceptsProgressTotal(progress.total, job: job) {
                if !seenFirstStep {
                    seenFirstStep = true
                    loadEndTime = Date()
                    let loadSecs = loadEndTime.map { $0.timeIntervalSince(jobStartTime) } ?? 0
                    let label = "▸ \(Spec.encodingLabel)...  (loaded in \(RunnerSupport.formatDuration(loadSecs)))\n"
                    job.log = RunnerSupport.insertBeforeLastLine(job.log, text: label)
                }
                if !seenLastStep, progress.current == progress.total {
                    seenLastStep = true
                    denoiseEndTime = Date()
                    if !job.log.hasSuffix("\n") {
                        job.log += "\n"
                    }
                    job.log += "▸ Decoding image...\n"
                }
                job.isDenoising = true
                job.currentStep = progress.current
                job.totalSteps = progress.total
                if let elapsed = progress.elapsed, let remaining = progress.remaining {
                    job.stepTiming = "\(elapsed) elapsed · \(remaining) left"
                }
            }
        }

        process.waitUntilExit()
        currentProcess = nil

        let stopped = stoppedProcess === process
        let outputComplete = isMultiSeed
            ? batchPaths.allSatisfy { RunnerSupport.isPNGComplete(at: $0.path) }
            : RunnerSupport.isPNGComplete(at: outputTemplate)
        if RunnerSupport.runSucceeded(
            exitStatus: process.terminationStatus, stopped: stopped, outputComplete: outputComplete
        ) {
            let totalSecs = Date().timeIntervalSince(jobStartTime)
            let decodeSecs = denoiseEndTime.map { Date().timeIntervalSince($0) }
            let timingLabel = decodeSecs.map { "decoded in \(RunnerSupport.formatDuration($0)) · " } ?? ""

            // Feed the learned-timing model. Only record clean runs where we saw the full
            // denoise span; per-step cost is keyed by megapixels (see TimingStore). A stopped
            // run's decode time includes mflux's shutdown cleanup, so it isn't recorded.
            if !stopped, let loadEnd = loadEndTime, let denoiseEnd = denoiseEndTime, job.totalSteps > 0 {
                timing.record(TimingStore.CompletedRun(
                    model: Spec.timingModelKey(job: job),
                    quantize: job.quantize, lowRam: Spec.timingLowRam(job: job),
                    loadSec: loadEnd.timeIntervalSince(jobStartTime),
                    denoiseSec: denoiseEnd.timeIntervalSince(loadEnd),
                    decodeSec: decodeSecs,
                    steps: job.totalSteps,
                    megapixels: Double(job.width * job.height) / 1_000_000
                ))
            }

            if isMultiSeed {
                // Reconcile against the disk (the poller may have been cancelled before
                // the last image) so the job only ever claims images that actually landed.
                let verified = RunnerSupport.reconcileBatch(batchPaths, recorded: recordedThisRun) { seed, path in
                    recordImage(
                        job: job, seed: seed,
                        startedAt: job.startedAt ?? Date(), generatedAt: Date(), path: path
                    )
                }
                guard !verified.isEmpty else {
                    let reason = RunnerSupport.noImageReason(
                        log: job.log, destination: batchPaths.first?.path ?? outputTemplate
                    )
                    job.log += "⚠️  \(reason)\n"
                    finishJob(job, status: .failed(reason), stepDir: stepDir)
                    return
                }
                let paths = verified.map(\.path)
                job.outputPaths = paths
                job.outputThumbnails = await RunnerSupport.makeThumbnails(for: paths)
                job.outputPath = paths.first
                job.thumbnailData = job.outputThumbnails.first
                job.completedSeedsInBatch = verified.count
                // The poller landed most of these already; only the ones it missed land here.
                for path in paths {
                    land(path)
                }

                job.log += "▸ Saved \(verified.count) images  (\(timingLabel)total \(RunnerSupport.formatDuration(totalSecs)))\n"
            } else {
                guard RunnerSupport.isPNGComplete(at: outputTemplate) else {
                    let reason = RunnerSupport.noImageReason(log: job.log, destination: outputTemplate)
                    job.log += "⚠️  \(reason)\n"
                    finishJob(job, status: .failed(reason), stepDir: stepDir)
                    return
                }
                job.outputPath = outputTemplate
                job.log += "▸ Saved to: \(outputTemplate)  (\(timingLabel)total \(RunnerSupport.formatDuration(totalSecs)))\n"
                job.thumbnailData = RunnerSupport.loadThumbnail(at: outputTemplate)
                recordImage(
                    job: job, seed: job.resolvedSeed ?? job.seed,
                    startedAt: job.startedAt, generatedAt: Date(), path: outputTemplate
                )
                land(outputTemplate)
            }
            finishJob(job, status: .completed, stepDir: stepDir)
        } else if stopped {
            // Stop, however it ended: killed by the signal, or mflux caught SIGTERM,
            // cleaned up and exited 143.
            if isMultiSeed {
                landBatchRemainder(job, batchPaths: batchPaths)
            }
            finishJob(job, status: .cancelled, stepDir: stepDir)
        } else if process.terminationReason == .uncaughtSignal {
            let reason = RunnerSupport.crashReason("The generation process", signal: process.terminationStatus)
            job.log += "⚠️  \(reason)\n"
            if isMultiSeed {
                landBatchRemainder(job, batchPaths: batchPaths)
            }
            finishJob(job, status: .failed(reason), stepDir: stepDir)
        } else {
            let lastLine = job.log.components(separatedBy: "\n")
                .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "Unknown error"
            if isMultiSeed {
                landBatchRemainder(job, batchPaths: batchPaths)
            }
            finishJob(job, status: .failed(lastLine), stepDir: stepDir)
        }
    }

    // MARK: - Warm-driver execution

    private func runViaDriver(
        _ driver: MfluxDriverController,
        request: DriverGenerateRequest,
        job: Job,
        stepDir: URL,
        timing: TimingStore
    ) async {
        driverJobActive = true
        defer {
            driverJobActive = false
            driver.onLog = nil
        }

        let jobStart = Date()
        let progress = DriverRunProgress()
        let warmAtStart = driver.loadedFingerprint == request.fingerprint
        job.log += warmAtStart ? "▸ Model warm — \(Spec.encodingLabel)...\n" : "▸ Loading model...\n"
        job.statusLine = warmAtStart ? "\(Spec.encodingLabel)…" : "Loading model…"
        driver.onLog = { [weak job] chunk in
            guard let job else { return }
            job.log = RunnerSupport.appendLog(chunk, to: job.log, stepwiseDir: stepDir.path)
            // Drive the visible step and ETA straight from tqdm — the exact line the CLI
            // prints — so the numbers match it precisely. The structured `progress` events
            // run slightly ahead of tqdm and carry no timing, so they are used only for
            // internal timing markers (see handleDriverEvent).
            guard let bar = JobProgressParser.parseStep(from: RunnerSupport.logTail(job.log)),
                  Spec.acceptsProgressTotal(bar.total, job: job) else { return }
            job.isDenoising = true
            job.currentStep = bar.current
            job.totalSteps = bar.total
            if let elapsed = bar.elapsed, let remaining = bar.remaining {
                job.stepTiming = "\(elapsed) elapsed · \(remaining) left"
            }
        }

        let result = await driver.run(request: request) { [weak self, weak job] event in
            guard let self, let job else { return }
            handleDriverEvent(event, job: job, progress: progress)
        }

        switch result {
        case .completed:
            await finalizeDriverCompletion(
                job: job, jobStart: jobStart, progress: progress, timing: timing, stepDir: stepDir
            )
        case .cancelled:
            finishJob(job, status: .cancelled, stepDir: stepDir)
        case let .failed(message):
            job.log += "⚠️  \(message)\n"
            finishJob(job, status: .failed(message), stepDir: stepDir)
        }
    }

    private func handleDriverEvent(_ event: DriverEvent, job: Job, progress: DriverRunProgress) {
        switch event.event {
        case "loading":
            job.statusLine = event.component == "text_encoder" ? "Loading text encoder…" : "Loading model…"
        case "loaded":
            progress.loadEnd = Date()
            let memory = event.memoryGb.map { String(format: " · %.1f GB", $0) } ?? ""
            let seconds = event.seconds.map { "in \(RunnerSupport.formatDuration($0))" } ?? ""
            job.log += "▸ Model loaded \(seconds)\(memory)\n▸ \(Spec.encodingLabel)...\n"
            job.statusLine = "\(Spec.encodingLabel)…"
        case "progress":
            // The visible step/ETA come from tqdm in the log (see onLog); this structured
            // event only marks the denoise end for the learned-timing model.
            guard let step = event.step, let total = event.total else { return }
            if step == total {
                progress.denoiseEnd = Date()
            }
        case "image":
            guard let seed = event.seed, let path = event.path else { return }
            // mflux swallows a failed save, so the event alone doesn't mean the file landed.
            guard RunnerSupport.isPNGComplete(at: path) else {
                progress.missing.append(path)
                return
            }
            let generatedAt = Date()
            recordImage(
                job: job, seed: seed,
                startedAt: progress.lastImageAt ?? job.startedAt,
                generatedAt: generatedAt, path: path
            )
            progress.lastImageAt = generatedAt
            guard progress.land(seed: seed, path: path) else { return }
            job.completedSeedsInBatch = progress.landed.count
            land(path)
        default:
            break
        }
    }

    private func finalizeDriverCompletion(
        job: Job,
        jobStart: Date,
        progress: DriverRunProgress,
        timing: TimingStore,
        stepDir: URL
    ) async {
        let totalSecs = Date().timeIntervalSince(jobStart)
        // Only cold-start driver runs feed the learned-timing model: warm runs
        // have no load phase and would drag the load estimate toward zero.
        if let loadEnd = progress.loadEnd, let denoiseEnd = progress.denoiseEnd, job.totalSteps > 0 {
            timing.record(TimingStore.CompletedRun(
                model: Spec.timingModelKey(job: job),
                quantize: job.quantize, lowRam: Spec.timingLowRam(job: job),
                loadSec: loadEnd.timeIntervalSince(jobStart),
                denoiseSec: denoiseEnd.timeIntervalSince(loadEnd),
                decodeSec: nil,
                steps: job.totalSteps,
                megapixels: Double(job.width * job.height) / 1_000_000
            ))
        }

        let paths = progress.landed.map(\.path)
        guard !paths.isEmpty else {
            // Built here, not at the event: mflux's ERROR line comes on stderr and
            // can arrive after the image event on stdout.
            let reason = RunnerSupport.noImageReason(
                log: job.log, destination: progress.missing.first ?? "the library folder"
            )
            job.log += "⚠️  \(reason)\n"
            finishJob(job, status: .failed(reason), stepDir: stepDir)
            return
        }
        if job.seeds.isEmpty {
            job.outputPath = paths[0]
            job.thumbnailData = RunnerSupport.loadThumbnail(at: paths[0])
            land(paths[0])
            job.log += "▸ Saved to: \(paths[0])  (total \(RunnerSupport.formatDuration(totalSecs)))\n"
        } else {
            job.seeds = progress.landed.map(\.seed)
            job.outputPaths = paths
            job.outputThumbnails = await RunnerSupport.makeThumbnails(for: paths)
            job.outputPath = paths.first
            job.thumbnailData = job.outputThumbnails.first
            job.completedSeedsInBatch = paths.count
            for path in paths {
                land(path)
            }
            job.log += "▸ Saved \(paths.count) images  (total \(RunnerSupport.formatDuration(totalSecs)))\n"
        }
        finishJob(job, status: .completed, stepDir: stepDir)
    }

    // MARK: - Batch polling

    private func startBatchPoller(job: Job, paths: [(seed: Int, path: String)]) {
        batchPollingTask?.cancel()
        batchPollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var found = Set<String>()
            var perImageStartTime = job.startedAt ?? Date()
            while found.count < paths.count, !Task.isCancelled {
                for item in paths where !found.contains(item.path) {
                    guard FileManager.default.fileExists(atPath: item.path),
                          RunnerSupport.isPNGComplete(at: item.path) else { continue }
                    found.insert(item.path)
                    let imageGeneratedAt = Date()
                    recordImage(
                        job: job, seed: item.seed,
                        startedAt: perImageStartTime, generatedAt: imageGeneratedAt, path: item.path
                    )
                    perImageStartTime = imageGeneratedAt
                    job.completedSeedsInBatch = found.count
                    land(item.path)
                }
                if found.count < paths.count {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
    }

    // MARK: - Finish / utilities

    private func buildOutputPath(job: Job, settings: AppSettings, seed: Int) -> String? {
        let dir = BoardName.folderName(job.board).map { "\(settings.outputDir)/\($0)" } ?? settings.outputDir
        do {
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: dir), withIntermediateDirectories: true
            )
        } catch { return nil }
        // Multi-seed: no {seed} placeholder — mflux rewrites the path itself (it appends _seed_{seed} to the stem,
        // so image_ts.png → image_ts_seed_42.png), so the guard checks every expanded path.
        let seeds = job.seeds
        return RunnerSupport.uniqueOutputPath(
            dir: dir, prefix: Spec.outputPrefix, timestamp: Int(Date().timeIntervalSince1970),
            seed: seeds.isEmpty ? seed : nil
        ) { candidate in
            let paths = seeds.isEmpty
                ? [candidate]
                : RunnerSupport.expandedPaths(from: candidate, seeds: seeds).map(\.path)
            return paths.contains { path in
                let fm = FileManager.default
                return fm.fileExists(atPath: path) || fm.fileExists(atPath: MetadataSidecar.sidecarURL(for: path).path)
            }
        }
    }

    /// Writes the job's sidecar, then embeds the app's metadata block into the image off the
    /// main actor. The image is already saved, so landing doesn't wait and a failed embed
    /// (which ``ImageMetadataWriter`` logs) is not a job failure. The embed writes only to
    /// the file that landed: if Remove Prompt and Settings (or its undo) has put another
    /// file in its place first, that file is left as it is.
    private func recordImage(job: Job, seed: Int, startedAt: Date?, generatedAt: Date, path: String) {
        Spec.writeMetadata(job: job, seed: seed, startedAt: startedAt, generatedAt: generatedAt, path: path)
        recordedThisRun.insert(path)
        let include = embedsSettings
        // Read before the image lands, so before anything in the app can replace it. An SMB
        // server with no file IDs makes inodes from names, and there the check can't tell.
        guard let landed = GalleryTrash.fileNumber(of: path) else { return }
        Task.detached(priority: .utility) {
            ImageMetadataWriter.embedFromSidecar(at: path, includeSettings: include, onlyIfFile: landed)
        }
    }

    /// A batch that ended early, stopped or failed: the seeds saved after the
    /// poller's last pass still need their sidecars and a landing, and the
    /// finish counts them.
    private func landBatchRemainder(_ job: Job, batchPaths: [(seed: Int, path: String)]) {
        let verified = RunnerSupport.reconcileBatch(batchPaths, recorded: recordedThisRun) { seed, path in
            recordImage(
                job: job, seed: seed,
                startedAt: job.startedAt ?? Date(), generatedAt: Date(), path: path
            )
        }
        job.completedSeedsInBatch = verified.count
        for item in verified {
            land(item.path)
        }
    }

    /// Publishes one image of the current run reaching disk. The first image a
    /// run lands stays its ``Landing/firstPath``.
    private func land(_ path: String) {
        guard landedThisRun.insert(path).inserted else { return }
        let firstPath = landing.flatMap { $0.run == runCount ? $0.firstPath : nil } ?? path
        landing = Landing(seq: (landing?.seq ?? 0) + 1, run: runCount, firstPath: firstPath)
    }

    private func finishJob(_ job: Job, status: JobStatus, stepDir: URL) {
        stopWeightWatch()
        comfyStopRequested = false
        batchPollingTask?.cancel()
        batchPollingTask = nil
        stepwiseWatcher.stop()
        try? FileManager.default.removeItem(at: stepDir)
        job.status = status
        job.completedAt = Date()
        switch status {
        case .completed:
            let images = RunnerSupport.imagesLanded(outputPath: job.outputPath, outputPaths: job.outputPaths)
            onImagesLanded?(images)
            let newest = job.outputPaths.last ?? job.outputPath
            onJobFinished?(JobFinish(family: Spec.family, outcome: .completed(images: images, newestImage: newest)))
        case let .failed(message):
            let summary = FailureSummary.notificationBody(message: message, log: job.log)
            onJobFinished?(JobFinish(family: Spec.family, outcome: .failed(summary: summary, images: landedThisRun.count)))
        default:
            break
        }
        job.latestStepwisePath = nil
        job.stepTiming = nil
        job.isDenoising = false
        if case .running = status {} else {
            activeJob = nil
        }
    }

    // MARK: - Weight downloads

    /// Polls `model`'s cache folder until denoising starts, publishing
    /// ``weightFetch`` while hf writes into it and the folder keeps growing.
    private func watchWeightFetch(model: String, job: Job, settings: AppSettings) {
        stopWeightWatch()
        guard ModelDownloadStore.needsFetch(model, offline: settings.hfOffline) else { return }
        let folder = ModelDownloadStore.cacheFolder(repo: model, hubDir: settings.hfHubDir)
        let known = FluxModelVariant.publishedSizeBytes(repo: model) ?? KandinskyModel.publishedSizeBytes(repo: model)
        weightWatch = Task { [weak self] in
            let status = { await Task.detached(priority: .utility) { ModelDownloadStore.blobStatus(in: folder) }.value }
            var lastBytes = await status().bytes
            var lastGrowth: Date?
            var startedAt: Date?
            while !Task.isCancelled, !job.isDenoising {
                try? await Task.sleep(for: .seconds(1))
                let blobs = await status()
                guard let self, !Task.isCancelled else { return }
                let now = Date()
                if blobs.bytes > lastBytes {
                    lastGrowth = now
                }
                lastBytes = blobs.bytes
                guard RunnerSupport.weightsLanding(
                    fetching: blobs.fetching, secondsSinceGrowth: lastGrowth.map { now.timeIntervalSince($0) }
                ), !job.isDenoising else {
                    // Written only on a change: the preview observes it.
                    if weightFetch != nil {
                        weightFetch = nil
                    }
                    continue
                }
                let since = startedAt ?? Date()
                if startedAt == nil {
                    startedAt = since
                    if known == nil, weightFetchTotal?.repo != model {
                        lookUpWeightSize(model, settings: settings)
                    }
                }
                let looked = weightFetchTotal.flatMap { $0.repo == model ? $0.bytes : nil }
                weightFetch = DownloadProgress(
                    bytes: blobs.bytes, totalBytes: known ?? looked,
                    elapsed: .seconds(Int(now.timeIntervalSince(since)))
                )
            }
            // A cancelled watch was cleared by stopWeightWatch(), and a newer one may be publishing.
            if !Task.isCancelled {
                self?.weightFetch = nil
            }
        }
    }

    private func lookUpWeightSize(_ repo: String, settings: AppSettings) {
        Task { [weak self] in
            guard let bytes = await HubRepoSize.hf(HFDownloadSpec(repo: repo, revision: nil, include: []), settings) else { return }
            self?.weightFetchTotal = (repo, bytes)
        }
    }

    private func stopWeightWatch() {
        weightWatch?.cancel()
        weightWatch = nil
        weightFetch = nil
    }

    // MARK: - Remote ComfyUI execution

    /// Logs a ComfyUI run's failure, after the fixed line ``FailureSummary`` reads
    /// when the server didn't answer.
    private func logComfyFailure(_ error: Error, job: Job) {
        if case .unreachable? = error as? ComfyUIError {
            job.log += FailureSummary.comfyUnreachableMarker + "\n"
        }
        job.log += "\(error.localizedDescription)\n"
    }

    private func makeComfyTarget(job: Job, settings: AppSettings) async throws -> ComfyTarget? {
        // The per-family segment (mflux / ComfyUI) is the intent gate: mflux routes locally even when a URL is set.
        guard settings.comfyBackendEnabled[Spec.family.id] == true else { return nil }
        let url = settings.comfyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return nil }
        let client = ComfyUIClient(config: .init(baseURL: url, apiKey: nil))
        // Expose the client while the spec prepares (e.g. uploads a source image) so Stop already routes into this run.
        comfyClient = client
        defer { comfyClient = nil }
        // Marks the log as a server run, so its failure is explained as the server's (FailureSummary).
        let marker = FailureSummary.comfyRunMarker + url + "\n"
        let graph: ComfyGraph?
        do {
            graph = try await Spec.comfyGraph(job: job, settings: settings, client: client)
        } catch {
            job.log += marker
            throw error
        }
        guard let graph else { return nil }
        job.log += marker
        return ComfyTarget(client: client, graph: graph)
    }

    /// Downloads `out` to a hidden sibling of `local` only this run knows, makes it ready there
    /// (``comfyImageIsClean(_:seed:job:)``), then moves it in, unless something else has put a
    /// file at `local` meanwhile. False, with the reason logged and only the staging file
    /// removed, when the image didn't land.
    private func fetchComfyImage(
        _ out: ComfyOutputFile, from client: ComfyUIClient, to local: String, seed: Int, job: Job
    ) async -> Bool {
        let staging = (local as NSString).deletingLastPathComponent + "/.comfy-download-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: staging) }
        guard await client.downloadOutput(filename: out.filename, subfolder: out.subfolder, type: out.type, to: staging) else {
            job.log += "Seed \(seed): download failed, skipped\n"
            return false
        }
        guard await comfyImageIsClean(staging, seed: seed, job: job) else { return false }
        do {
            try FileManager.default.moveItem(atPath: staging, toPath: local)
        } catch {
            job.log += "Seed \(seed): could not save the image (\(error.localizedDescription)), skipped\n"
            return false
        }
        return true
    }

    /// With embedding off, ComfyUI's `prompt` and `workflow` chunks come out of the download
    /// while it is still the run's own staging file, so the image never lands with them and
    /// nothing can hand it to another app with them. False when they can't be removed: the
    /// image isn't kept.
    private func comfyImageIsClean(_ staging: String, seed: Int, job: Job) async -> Bool {
        guard !embedsSettings else { return true }
        if await Task.detached(priority: .utility, operation: { ImageMetadataWriter.clean(at: staging) }).value {
            return true
        }
        job.log += "Seed \(seed): could not remove ComfyUI's prompt and workflow from the image, so it wasn't kept\n"
        return false
    }

    /// Execute a job on the remote server and land its image(s) exactly like a local run. For multi-seed jobs, one workflow is
    /// submitted per seed (each with that seed), landing at the canonical `_seed_{N}` path; single-seed jobs submit once and land at
    /// `ctx.outputFile`. ComfyUI's SaveImage node takes no subfolder input — server-side output routing is controlled by the server's own
    /// config, not this client.
    private func runViaComfyUI(_ target: ComfyTarget, job: Job, ctx: JobRunContext, stepDir: URL) async {
        let client = target.client
        // Expose the active client so cancel() can route Stop into this remote run; cleared on every exit path.
        comfyClient = client
        defer { comfyClient = nil }

        // Resolve the seed list exactly as a local multi-seed run does: `job.seeds` when set (batch count or keyboard shortcut),
        // else the single effective seed from ctx (which is random for -1).
        let seedsToRun = job.seeds.isEmpty ? [ctx.seed] : Array(job.seeds)

        do {
            var landedPaths: [String] = []
            var landedSeeds: [Int] = []
            // Per-image timing window, mirroring the local mflux path's perImageStartTime/imageGeneratedAt. The first seed spans run-start
            // -> its landing; each subsequent seed spans the previous seed's landing -> its own. Capturing generatedAt once up front (the
            // old behavior) made every sidecar report ~0s because it was stamped before any image existed.
            var perSeedStartTime = job.startedAt ?? Date()

            for (index, seed) in seedsToRun.enumerated() {
                guard !Task.isCancelled else { throw CancellationError() }
                if index > 0 {
                    job.log += "── Batch \(index + 1)/\(seedsToRun.count): seed \(seed) ──\n"
                }
                let workflow = target.graph.build(seed) // seed resolved at run time (may be random for -1)
                // Track the highest executing-node seen for this seed. The client also fires a coarse heartbeat frame every second with
                // currentNode==0 (for the elapsed clock); without this, those ticks would clobber "Node X/N" back to a bare phase label and
                // make it flicker.
                var lastSeenNode = 0
                job.statusLine = "Submitting to ComfyUI…"
                let outputs = try await client.generate(
                    workflow: workflow, totalNodes: target.graph.totalNodes, totalSteps: target.graph.totalSteps
                ) { prog in
                    if !prog.isDenoising {
                        return
                    }
                    // Coarse stage text for the bottom status line; carries the executing-node position when the server reports it. The
                    // batch
                    // progress (X/Y images) lives in the top-right queueStatusLabel, so we don't repeat it here.
                    let phase = prog.phaseLabel ?? "Generating"
                    if prog.currentNode > lastSeenNode {
                        lastSeenNode = prog.currentNode
                    }
                    var detail = ""
                    if lastSeenNode > 0 && prog.totalNodes > 1 {
                        detail += "Node \(lastSeenNode)/\(prog.totalNodes)"
                    }
                    job.statusLine = detail.isEmpty ? phase : "\(phase) · \(detail)"
                }

                // Land the (single) output for this seed. Primary (first) image goes to `ctx.outputFile` when not multi-seed, else the
                // canonical `_seed_{N}` name matching a local run's expandedPaths.
                guard !outputs.isEmpty else {
                    job.log += "Seed \(seed): ComfyUI returned no image, skipped\n"
                    continue
                }
                let out = outputs[0]
                let local = seedsToRun.count == 1
                    ? ctx.outputFile
                    : RunnerSupport.expandedPaths(from: ctx.outputFile, seeds: [seed])[0].path
                guard await fetchComfyImage(out, from: client, to: local, seed: seed, job: job) else { continue }

                // Stamp the per-image window end only now that this seed's image has landed on disk, so the sidecar records real elapsed
                // time (run-start -> first landing; previous landing -> next for batches), not ~0s.
                let imageGeneratedAt = Date()
                recordImage(job: job, seed: seed, startedAt: perSeedStartTime, generatedAt: imageGeneratedAt, path: local)
                perSeedStartTime = imageGeneratedAt
                landedPaths.append(local)
                landedSeeds.append(seed)

                // Stream each image into the UI as it lands, mirroring startBatchPoller, so the gallery rescans per image and
                // selects the first. Thumbnails are loaded by the gallery from disk during its own scan, not attached here per-seed.
                if landedPaths.count == 1 {
                    job.resolvedSeed = seed
                }
                land(local)
                job.completedSeedsInBatch = landedPaths.count
            }

            guard !landedPaths.isEmpty else {
                finishJob(job, status: .failed("ComfyUI produced no retrievable image"), stepDir: stepDir); return
            }
            if seedsToRun.count == 1 {
                job.outputPath = landedPaths[0]
            } else {
                // expandBatchJob zips job.seeds with job.outputPaths: a seed whose download failed must
                // leave both lists, or every later image is labelled with the previous seed.
                job.seeds = landedSeeds
                job.outputPaths = landedPaths
                job.outputPath = landedPaths.first
            }
            finishJob(job, status: .completed, stepDir: stepDir)
        } catch is CancellationError {
            job.status = .cancelled
            finishJob(job, status: .cancelled, stepDir: stepDir)
        } catch {
            logComfyFailure(error, job: job)
            finishJob(job, status: .failed(error.localizedDescription), stepDir: stepDir)
        }
    }
}

extension JobRunner: JobOutcomeReporting {}
