import Foundation

/// What an `hf download` fetches: a repo, optionally pinned to a revision and
/// narrowed to files matching `include` patterns.
nonisolated struct HFDownloadSpec: Hashable, Sendable {
    let repo: String
    let revision: String?
    let include: [String]
}

/// A probe's answer may omit `include`, which then means "the whole repo".
nonisolated extension HFDownloadSpec: Decodable {
    private enum CodingKeys: String, CodingKey {
        case repo, revision, include
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        repo = try container.decode(String.self, forKey: .repo)
        revision = try container.decodeIfPresent(String.self, forKey: .revision)
        include = try container.decodeIfPresent([String].self, forKey: .include) ?? []
    }
}

/// What a download is for. Each target downloads independently of the others.
enum DownloadTarget: Hashable {
    case weights(FluxModelVariant, quantize: Int)
    case seedVR2(is7B: Bool)
    case kandinsky(KandinskyModel, quantize: Int)

    /// The family whose row in the Models window shows it, for an upscaler's.
    var upscaler: ModelFamily? {
        switch self {
        case .weights: nil
        case .seedVR2: .seedvr2
        case .kandinsky: .kandinsky
        }
    }
}

/// Model downloads: an `hf download` of the mflux-community repo a model loads
/// at a precision (``FluxModelVariant/publishedRepoID(quantize:)``), or another
/// ``HFDownloadSpec``.
///
/// The app owns them, not the page, so switching models or closing a window
/// doesn't stop one (#27). There is at most one run per target, and a run only
/// ever writes to itself, so a run that was cancelled or replaced can't launch
/// or change a newer one's row (#43).
@Observable
final class WeightDownloadStore {
    /// Builds the process that downloads a repo. Swapped out in tests.
    /// `hubDir` is the run's, from its start: the models folder can change while it waits.
    typealias MakeProcess = (_ spec: HFDownloadSpec, _ hubDir: URL, _ settings: AppSettings) throws -> Process

    enum Phase: Equatable {
        case running, done, failed(String)
    }

    @Observable
    final class Run {
        /// What this run is for. For weights, the level it fetches is part of
        /// it: what the row reports, and what Retry starts again (#26).
        let target: DownloadTarget
        let spec: HFDownloadSpec
        /// The size the download heads for. Nil until a lookup answers, for
        /// a download whose size the app doesn't know (HIG-W5-01).
        var totalBytes: Int64?
        /// The folder's bytes when the run began, for a run of some of a repo's
        /// files: SeedVR2's 3B and 7B share one repo, so the other size's
        /// files would count as this run's. Zero for a whole repo. Measured
        /// again once abandoned partials are swept, just before hf starts.
        var baselineBytes: Int64
        /// The hub cache the run downloads into, as it was at the start: the
        /// models folder can change while it runs.
        let hubDir: URL
        /// The repo this run downloads.
        var repo: String {
            spec.repo
        }

        /// The hub folder the download lands in.
        var folder: URL {
            ModelDownloadStore.cacheFolder(repo: repo, hubDir: hubDir)
        }

        let startedAt = Date()
        var phase: Phase = .running
        var log = ""
        @ObservationIgnored fileprivate var process: Process?
        @ObservationIgnored fileprivate var cancelled = false

        init(target: DownloadTarget, spec: HFDownloadSpec, totalBytes: Int64?, hubDir: URL, baselineBytes: Int64 = 0) {
            self.target = target
            self.spec = spec
            self.totalBytes = totalBytes
            self.hubDir = hubDir
            self.baselineBytes = baselineBytes
        }
    }

    /// The bundled (or Custom Python) `hf`.
    private static let toolProcess: MakeProcess = { spec, hubDir, settings in
        // The Hugging Face CLI is `hf` now — `huggingface-cli` is a deprecated no-op shim.
        let hf = try settings.toolchain.command(.hf)
        let process = Process()
        process.executableURL = hf.executableURL
        process.arguments = hf.arguments + downloadArgs(spec, hubDir: hubDir)
        process.environment = settings.buildEnvironment()
        return process
    }

    /// The `hf` arguments for `spec`, into `hubDir`, the folder the run's meter watches.
    static func downloadArgs(_ spec: HFDownloadSpec, hubDir: URL) -> [String] {
        var args = ["download", spec.repo, "--cache-dir", hubDir.path]
        if let revision = spec.revision {
            args += ["--revision", revision]
        }
        for pattern in spec.include {
            args += ["--include", pattern]
        }
        return args
    }

    // MARK: - Progress

    /// What `run`'s row shows while it downloads: what its folder gained, of its size.
    static func meter(for run: Run) -> DownloadMeter {
        let folder = run.folder
        let baseline = run.baselineBytes
        return DownloadMeter(
            startedAt: run.startedAt,
            bytes: { max(0, ModelDownloadStore.blobBytes(in: folder) - baseline) },
            partialBytes: { ModelDownloadStore.partialBytes(in: folder) },
            totalBytes: run.totalBytes
        )
    }

    /// The `hf cache rm` arguments that delete `repo` from the hub cache.
    /// huggingface_hub links a repo's blobs into hub/blobs/, a store shared
    /// across the whole cache, so removing the repo folder by hand leaves the
    /// weights behind and the next `hf download` relinks them instead of
    /// fetching. `hf cache rm` frees them once no other repo uses them.
    static func removeArgs(repo: String, hubDir: URL) -> [String] {
        ["cache", "rm", "model/\(repo)", "--yes", "--cache-dir", hubDir.path]
    }

    /// The `hf cache rm` arguments that delete some of `repo`'s files, in
    /// every cached revision. hf frees a file's blob once nothing else uses it.
    static func removeFileArgs(repo: String, paths: [String], hubDir: URL) -> [String] {
        ["cache", "rm"] + paths.map { "hf://models/\(repo)/\($0)" } + ["--yes", "--cache-dir", hubDir.path]
    }

    /// The files removing `spec`'s download deletes while `kept` stays on
    /// disk: its own, less any `kept` shares (SeedVR2's sizes share a VAE).
    /// Nil deletes the whole repo: nothing is kept, or `kept` is another repo.
    static func filesToRemove(_ spec: HFDownloadSpec, keeping kept: HFDownloadSpec?) -> [String]? {
        guard let kept, kept.repo == spec.repo, !spec.include.isEmpty else { return nil }
        return spec.include.filter { !kept.include.contains($0) }
    }

    /// Appends tool output to a log the way a terminal shows it: `\r` rewinds
    /// the line, and an ANSI cursor-up removes it (hf's stacked progress bars).
    static func appendLog(_ chunk: String, to log: String) -> String {
        var result = log
        var idx = chunk.startIndex
        while idx < chunk.endIndex {
            let char = chunk[idx]
            idx = chunk.index(after: idx)
            if char == "\u{1B}" {
                // ESC — consume the full CSI sequence \x1b[<params><letter>
                guard idx < chunk.endIndex, chunk[idx] == "[" else { continue }
                idx = chunk.index(after: idx)
                while idx < chunk.endIndex && !chunk[idx].isLetter {
                    idx = chunk.index(after: idx)
                }
                guard idx < chunk.endIndex else { continue }
                let cmd = chunk[idx]
                idx = chunk.index(after: idx)
                if cmd == "A" {
                    // Cursor up: remove current line and the \n above it, moving to end of previous line
                    if let nl = result.lastIndex(of: "\n") {
                        result = String(result[result.startIndex ..< nl])
                    } else {
                        result = ""
                    }
                }
            } else if char == "\r" {
                if let nl = result.lastIndex(of: "\n") {
                    result = String(result[...nl])
                } else {
                    result = ""
                }
            } else {
                result.append(char)
            }
        }
        return result
    }

    /// The current run for each target: running, or finished and not yet dismissed.
    private(set) var runs: [DownloadTarget: Run] = [:]
    /// The runs still downloading, which ⌘Q asks about (HIG-W1-08).
    var runningCount: Int {
        runs.values.count { $0.phase == .running }
    }

    /// Changes whenever a run puts new weights on disk, or a delete removes them.
    private(set) var revision = UUID()

    @ObservationIgnored private let makeProcess: MakeProcess
    @ObservationIgnored private let sizeLookup: HubRepoSize.Lookup

    init(makeProcess: MakeProcess? = nil, sizeLookup: HubRepoSize.Lookup? = nil) {
        self.makeProcess = makeProcess ?? Self.toolProcess
        self.sizeLookup = sizeLookup ?? HubRepoSize.hf
    }

    // MARK: - Runs

    /// Starts fetching `model` at `quantize`, unless it's already downloading or
    /// has no published repo there (`custom`). Replaces a finished run's row.
    func start(model: FluxModelVariant, quantize: Int, settings: AppSettings) {
        guard let repo = model.publishedRepoID(quantize: quantize) else { return }
        start(
            .weights(model, quantize: quantize),
            spec: HFDownloadSpec(repo: repo, revision: nil, include: []),
            totalBytes: Int64(model.approximateSizeGB(quantize: quantize) * 1e9),
            settings: settings
        )
    }

    /// Starts fetching `spec` for `target`, unless that target is already
    /// downloading. Replaces a finished run's row. Without `totalBytes`, the
    /// Hub is asked for the size while the download runs.
    func start(_ target: DownloadTarget, spec: HFDownloadSpec, totalBytes: Int64?, settings: AppSettings) {
        guard runs[target]?.phase != .running else { return }
        let hubDir = settings.hfHubDir
        let baseline = spec.include.isEmpty
            ? 0 : ModelDownloadStore.blobBytes(in: ModelDownloadStore.cacheFolder(repo: spec.repo, hubDir: hubDir))
        let run = Run(target: target, spec: spec, totalBytes: totalBytes, hubDir: hubDir, baselineBytes: baseline)
        runs[target] = run
        if totalBytes == nil {
            Task { run.totalBytes = await sizeLookup(spec, settings) }
        }
        Task { await execute(run, settings: settings) }
    }

    /// Stops `target`'s download (the row's Cancel button). Its row goes once
    /// the process has exited.
    func cancel(_ target: DownloadTarget) {
        guard let run = runs[target], run.phase == .running else { return }
        run.cancelled = true
        run.process?.stopGracefully()
    }

    /// Clears `target`'s finished row and log. A running download carries on.
    func dismiss(_ target: DownloadTarget) {
        if let run = runs[target], run.phase != .running {
            runs[target] = nil
        }
    }

    /// Clears every finished run of `model`, as the Models window leaves it.
    func dismissFinished(_ model: FluxModelVariant) {
        for (target, _) in runs {
            if case let .weights(variant, _) = target, variant == model {
                dismiss(target)
            }
        }
    }

    /// Clears every finished run of `upscaler`, as the Models window leaves its row.
    func dismissFinished(upscaler: ModelFamily) {
        for target in runs.keys where target.upscaler == upscaler {
            dismiss(target)
        }
    }

    /// Drops every run that isn't running.
    func dismissFinished() {
        runs = runs.filter { $0.value.phase == .running }
    }

    /// Deletes `model`'s weights at `quantize`: any legacy mflux-save folder the
    /// app's old save pass wrote, and its hub cache repo through ``deleteRepo(_:settings:)``.
    func delete(model: FluxModelVariant, quantize: Int, settings: AppSettings) async {
        try? FileManager.default.removeItem(at: model.savedModelPath(quantize: quantize, in: settings.effectiveMfluxCacheDir))
        let hubDir = settings.hfHubDir
        if let folder = model.hubCacheFolder(quantize: quantize, hubDir: hubDir),
           let repo = HFCacheVerdictStore.repoID(cacheFolder: folder.lastPathComponent) {
            await deleteRepo(repo, settings: settings)
        } else {
            revision = UUID()
        }
    }

    /// Deletes `repo` from the hub cache through `hf cache rm`, removing its
    /// folder by hand if hf can't run (`hf cache prune` reclaims what that
    /// leaves in the shared store). Bumps ``revision``.
    func deleteRepo(_ repo: String, settings: AppSettings) async {
        let hubDir = settings.hfHubDir
        let args = Self.removeArgs(repo: repo, hubDir: hubDir)
        if await !runHF(args, settings: settings) {
            try? FileManager.default.removeItem(at: ModelDownloadStore.cacheFolder(repo: repo, hubDir: hubDir))
        }
        revision = UUID()
    }

    /// Deletes some of `repo`'s files through `hf cache rm`
    /// (``removeFileArgs(repo:paths:hubDir:)``). Bumps ``revision``. If hf
    /// can't run, the files stay: removing them by hand would leave their
    /// blobs in the shared store.
    func deleteFiles(_ paths: [String], repo: String, settings: AppSettings) async {
        if !paths.isEmpty {
            _ = await runHF(Self.removeFileArgs(repo: repo, paths: paths, hubDir: settings.hfHubDir), settings: settings)
        }
        revision = UUID()
    }

    /// Runs the bundled `hf` with `args` to completion. True if it exited 0.
    private func runHF(_ args: [String], settings: AppSettings) async -> Bool {
        guard let hf = try? settings.toolchain.command(.hf) else { return false }
        let process = Process()
        process.executableURL = hf.executableURL
        process.arguments = hf.arguments + args
        process.environment = settings.buildEnvironment()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
            }
        }
    }

    private func execute(_ run: Run, settings: AppSettings) async {
        let repo = run.repo
        run.log = "▸ Downloading \(repo) into the Hugging Face cache…\n"
        let hubDir = run.hubDir
        await Task.detached(priority: .utility) {
            ModelDownloadStore.removeAbandonedPartials(repo: repo, hubDir: hubDir)
        }.value
        if !run.spec.include.isEmpty {
            run.baselineBytes = ModelDownloadStore.blobBytes(in: run.folder)
        }
        // Cancelled before there was a process for Cancel to stop.
        guard !run.cancelled, runs[run.target] === run else {
            remove(run)
            return
        }
        let process: Process
        do {
            process = try makeProcess(run.spec, run.hubDir, settings)
        } catch {
            run.phase = .failed(error.localizedDescription)
            return
        }
        guard await stream(process, into: run) else { return }
        finish(run, process: process)
    }

    /// Runs `process` with stdout and stderr streamed into the run's log.
    /// Returns false, with the run failed, if it couldn't launch; otherwise
    /// returns once it has exited.
    private func stream(_ process: Process, into run: Run) async -> Bool {
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let chunks = TextChunkDecoder.stream(reading: pipe, endingWith: process)
        do { try process.run() } catch {
            run.phase = .failed(error.localizedDescription)
            return false
        }
        run.process = process
        for await chunk in chunks {
            run.log = Self.appendLog(chunk, to: run.log)
        }
        process.waitUntilExit()
        run.process = nil
        return true
    }

    private func finish(_ run: Run, process: Process) {
        let status = process.terminationStatus
        if status == 0 {
            run.log += "\n✓ Cached \(run.repo)."
            run.phase = .done
            revision = UUID()
        } else if run.cancelled {
            // Stopped with SIGINT, hf exits with status 1 ("Aborted!").
            remove(run)
        } else if process.terminationReason == .uncaughtSignal {
            run.phase = .failed("Download interrupted. Check the log below.")
        } else {
            run.phase = .failed("hf exited with status \(status). Check the log below.")
        }
    }

    /// Drops `run`'s row, unless a newer run has taken its place.
    private func remove(_ run: Run) {
        if runs[run.target] === run {
            runs[run.target] = nil
        }
    }
}
