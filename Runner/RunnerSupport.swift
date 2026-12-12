import AppKit
import Foundation

/// Stateless helpers shared by ``FluxJobRunner`` and ``Ideogram4JobRunner``.
///
/// Both runners drive an `mflux` subprocess the same way — streaming combined
/// stdout+stderr, normalizing carriage returns, detecting completed PNGs, and
/// building thumbnails — so that plumbing lives here once rather than being
/// copied per runner.
enum RunnerSupport {
    /// The INFO lines mflux logs for every image it saves. From mflux 0.21 they print
    /// for each stepwise preview too, and land after tqdm's newline-less bar, so the
    /// next update can't rewind over it.
    private static let saveLogMarkers = [
        "INFO: Image saved successfully at: ",
        "INFO: Metadata embedded successfully at: ",
    ]

    /// How long a download may go without growing before it no longer counts
    /// as one: it rides out a brief stall between files.
    static let weightsGrowthWindow: TimeInterval = 5

    /// Whether a run's model is coming down now: hf is writing a file into its
    /// cache folder, and the folder grew within the last few seconds. A partial
    /// left by an earlier crash doesn't grow, so it doesn't count, before or
    /// after the real download.
    static func weightsLanding(fetching: Bool, secondsSinceGrowth: TimeInterval?) -> Bool {
        guard fetching, let secondsSinceGrowth else { return false }
        return secondsSinceGrowth <= weightsGrowthWindow
    }

    /// The arguments with `optOut` (``MfluxProbes/embeddingOptOut(python:)``) added, so mflux
    /// writes no metadata of its own and the app embeds its one block after the image lands.
    /// Idempotent. Unchanged when the mflux has no opt-out: the app's block then replaces
    /// mflux's once the run has exited.
    static func withoutMfluxEmbedding(_ args: [String], optOut: String?) -> [String] {
        guard let optOut, !args.contains(where: { MfluxProbes.embeddingOptOuts.contains($0) }) else { return args }
        return args + [optOut]
    }

    /// The `--model` value in a run's arguments: the repo or folder mflux loads.
    static func modelArgument(_ args: [String]) -> String? {
        guard let flag = args.firstIndex(of: "--model"), args.indices.contains(flag + 1) else { return nil }
        return args[flag + 1]
    }

    /// The log's `$ tool args` line. A line break in an argument (a multi-line
    /// prompt) is written as `\n`, so the command stays on one line and
    /// ``FailureSummary`` can leave all of it out of its search for a cause.
    static func commandLine(tool: String, args: [String]) -> String {
        let flat = args.map {
            $0.replacingOccurrences(of: "\r\n", with: "\\n")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\n")
        }
        return "$ " + ([tool] + flat).joined(separator: " ")
    }

    /// Wires `process` to a single pipe for combined stdout+stderr and returns an
    /// `AsyncStream` yielding decoded output chunks. The caller is responsible for
    /// tracking the process (e.g. for cancellation).
    static func outputStream(for process: Process) -> AsyncStream<String> {
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        return TextChunkDecoder.stream(reading: pipe, endingWith: process)
    }

    /// Images a completed job saved: each of `outputPaths` for a batch, else
    /// the single `outputPath`.
    static func imagesLanded(outputPath: String?, outputPaths: [String]) -> Int {
        outputPaths.isEmpty ? (outputPath == nil ? 0 : 1) : outputPaths.count
    }

    /// Whether a finished CLI run produced its output. A Stop that lands during decode or
    /// save still gets the image written: mflux (since mflux#1027) saves it, then exits 143.
    nonisolated static func runSucceeded(exitStatus: Int32, stopped: Bool, outputComplete: Bool) -> Bool {
        exitStatus == 0 || (stopped && outputComplete)
    }

    /// True once a PNG is fully written — detected by the IEND chunk's trailing CRC,
    /// which is only present in a complete file.
    static func isPNGComplete(at path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { handle.closeFile() }
        let size = handle.seekToEndOfFile()
        guard size >= 12 else { return false }
        handle.seek(toFileOffset: size - 4)
        let tail = handle.readDataToEndOfFile()
        return tail.count == 4 && tail[0] == 0xAE && tail[1] == 0x42 && tail[2] == 0x60 && tail[3] == 0x82
    }

    /// Why a run that exited cleanly left no image at `destination`. mflux logs a
    /// failed save and still exits 0 (mflux-community/mflux#830), so its last
    /// `ERROR:` line is the reason when there is one.
    static func noImageReason(log: String, destination: String) -> String {
        let lastError = log.components(separatedBy: "\n").reversed().lazy
            .compactMap { line in line.range(of: "ERROR:").map { line[$0.upperBound...] } }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return lastError ?? "mflux reported success but wrote no image to \(destination)"
    }

    /// Center-crops the image at `path` to a square JPEG thumbnail. Decodes via
    /// ImageIO's downscaling path (no full-resolution decode) and is nonisolated so
    /// batches can be generated off the main actor.
    nonisolated static func loadThumbnail(at path: String) -> Data? {
        guard let cg = ThumbnailCache.makeThumbnailCGImage(forSourcePath: path) else { return nil }
        let side = min(cg.width, cg.height)
        let crop = CGRect(
            x: (cg.width - side) / 2, y: (cg.height - side) / 2,
            width: side, height: side
        )
        guard let squared = cg.cropping(to: crop) else { return nil }
        let rep = NSBitmapImageRep(cgImage: squared)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }

    /// Generates thumbnails for a completed batch off the main actor, in output order.
    static func makeThumbnails(for paths: [String]) async -> [Data] {
        await Task.detached(priority: .userInitiated) {
            paths.map { loadThumbnail(at: $0) ?? Data() }
        }.value
    }

    /// Re-verifies a finished batch against the filesystem: returns the `(seed, path)`
    /// pairs whose PNGs actually landed, invoking `record` (sidecar and embed) for any
    /// not in `recorded` (the batch poller is asynchronous and may be cancelled before
    /// it sees the last image, so the disk is the source of truth). Keyed on what the run
    /// recorded, not on a sidecar on disk: a sidecar alone doesn't mean the image has had
    /// its embed.
    static func reconcileBatch(
        _ batchPaths: [(seed: Int, path: String)],
        recorded: Set<String>,
        record: (Int, String) -> Void
    ) -> [(seed: Int, path: String)] {
        batchPaths.filter { item in
            guard FileManager.default.fileExists(atPath: item.path),
                  isPNGComplete(at: item.path) else { return false }
            if !recorded.contains(item.path) {
                record(item.seed, item.path)
            }
            return true
        }
    }

    /// Stepwise frame PNGs in `dir` (excluding composites and dotfiles), newest first by
    /// creation date. mflux names frames `seed_{seed}_step{N}of{M}.png`, so creation order
    /// tracks step order.
    private static func stepFrames(in dir: URL) -> [URL] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.creationDateKey]
        ) else { return [] }
        return files
            .filter {
                $0.pathExtension.lowercased() == "png"
                    && !$0.lastPathComponent.contains("composite")
                    && !$0.lastPathComponent.hasPrefix(".")
            }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                return a > b
            }
    }

    /// Newest *finished* PNG in `dir`, ignoring composites and dotfiles. Used to surface
    /// the latest stepwise preview.
    static func latestCompletePNG(in dir: URL) -> String? {
        stepFrames(in: dir).first { isPNGComplete(at: $0.path) }?.path
    }

    /// Newest PNG in `dir` regardless of whether it has finished writing. Used to attach a
    /// completion watcher to the frame mflux is currently writing.
    static func newestPNG(in dir: URL) -> String? {
        stepFrames(in: dir).first?.path
    }

    /// Expands a multi-seed output template into per-seed paths. mflux appends
    /// `_seed_{seed}` to the stem for each seed.
    static func expandedPaths(from template: String, seeds: [Int]) -> [(seed: Int, path: String)] {
        let url = URL(fileURLWithPath: template)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let dir = url.deletingLastPathComponent().path
        return seeds.map { seed in (seed: seed, path: "\(dir)/\(stem)_seed_\(seed).\(ext)") }
    }

    /// Output path `dir/prefix_timestamp[_seed].png`, with `_2`, `_3`, … inserted before the extension until `exists`
    /// reports no clash. `seed` is nil for multi-seed templates (mflux appends `_seed_N` itself). The timestamp has
    /// one-second resolution, so same-second jobs rely on this guard rather than the name alone.
    nonisolated static func uniqueOutputPath(
        dir: String, prefix: String, timestamp: Int, seed: Int?, exists: (String) -> Bool
    ) -> String {
        let base = seed.map { "\(prefix)_\(timestamp)_\($0)" } ?? "\(prefix)_\(timestamp)"
        var candidate = "\(dir)/\(base).png"
        var n = 2
        while exists(candidate) {
            candidate = "\(dir)/\(base)_\(n).png"
            n += 1
        }
        return candidate
    }

    /// `count` distinct random seeds for a batch. A repeated seed would share its
    /// `_seed_N` output file, and the per-seed pairing of a batch's outputs.
    static func randomSeeds(count: Int) -> [Int] {
        var seeds: [Int] = []
        var seen = Set<Int>()
        while seeds.count < count {
            let seed = Int(UInt32.random(in: 0 ..< UInt32.max))
            if seen.insert(seed).inserted {
                seeds.append(seed)
            }
        }
        return seeds
    }

    /// `seeds` without repeats, in first-seen order: a typed-in batch can repeat one.
    static func distinctSeeds(_ seeds: [Int]) -> [Int] {
        var seen = Set<Int>()
        return seeds.filter { seen.insert($0).inserted }
    }

    /// The warm driver's explicit per-seed output paths, named the way the CLI names them.
    static func driverOutputs(ctx: JobRunContext, seeds: [Int]) -> [DriverOutput] {
        guard !seeds.isEmpty else { return [DriverOutput(seed: ctx.seed, path: ctx.outputFile)] }
        return expandedPaths(from: ctx.outputFile, seeds: seeds).map { DriverOutput(seed: $0.seed, path: $0.path) }
    }

    /// The LoRA stack's part of a warm-driver fingerprint: a strength change reloads the model.
    static func driverLoraKey(_ loras: [LoraEntry]) -> String {
        loras.map { "\($0.path)@\(loraScaleText($0.strength))" }.joined(separator: ",")
    }

    /// The LoRA strengths a warm-driver request sends: those its fingerprint keys on, as
    /// `--lora-scales` sends them. The slider has no step, so a raw strength can differ from
    /// another that keys alike, and the warm model would apply the first job's strength to both.
    static func driverLoraScales(_ loras: [LoraEntry]) -> [Double] {
        loras.map { Double(loraScaleText($0.strength)) ?? $0.strength }
    }

    /// A strength at two decimals, the field's precision and the CLIs' `--lora-scales` format.
    private static func loraScaleText(_ strength: Double) -> String {
        String(format: "%.2f", strength)
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        if seconds < 60 {
            return String(format: "%.1fs", seconds)
        }
        return "\(Int(seconds) / 60)m \(Int(seconds) % 60)s"
    }

    /// Inserts `text` immediately before the last (possibly incomplete) line. Used to
    /// place stage markers ahead of tqdm output that has no trailing newline.
    static func insertBeforeLastLine(_ log: String, text: String) -> String {
        if let lastNewline = log.lastIndex(of: "\n") {
            let split = log.index(after: lastNewline)
            let head = String(log[...lastNewline]) // includes the \n
            let tail = String(log[split...]) // "" when \n was the last char
            return head + text + tail
        }
        return text + log
    }

    /// Appends `chunk` to `log`, honoring carriage returns by rewinding to the start of
    /// the current line — matching how a terminal renders tqdm progress bars.
    ///
    /// With `stepwiseDir`, mflux's save lines for files inside it are dropped: the app
    /// shows those previews itself. The final image's save lines are kept.
    static func appendLog(_ chunk: String, to log: String, stepwiseDir: String? = nil) -> String {
        let stepwisePrefix = stepwiseDir.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        var result = log
        for char in chunk {
            if char == "\n", let stepwisePrefix,
               let start = stepwiseSaveLineStart(in: result, stepwisePrefix: stepwisePrefix) {
                // Drop the line, newline included, so the bar it trailed stays the
                // current line and the next \r overwrites it.
                result.removeSubrange(start...)
            } else if char == "\r" {
                // Trim the current line in place rather than re-slicing the whole
                // string — tqdm emits \r many times per second on a growing log.
                if let nl = result.lastIndex(of: "\n") {
                    result.removeSubrange(result.index(after: nl)...)
                } else {
                    result.removeAll(keepingCapacity: true)
                }
            } else {
                result.append(char)
            }
        }
        return result
    }

    /// Where a stepwise-preview save line starts within the current (unterminated)
    /// line of `log`, or nil if that line isn't one. The marker must start the line or
    /// directly follow a tqdm bar, so a warning that quotes a save line is kept whole.
    private static func stepwiseSaveLineStart(in log: String, stepwisePrefix: String) -> String.Index? {
        let lineStart = log.lastIndex(of: "\n").map { log.index(after: $0) } ?? log.startIndex
        let line = log[lineStart...]
        for marker in saveLogMarkers {
            guard let range = line.range(of: marker, options: .backwards),
                  line[range.upperBound...].hasPrefix(stepwisePrefix) else { continue }
            let before = String(line[..<range.lowerBound])
            if before.isEmpty || (before.hasSuffix("]") && JobProgressParser.parseStep(from: before) != nil) {
                return range.lowerBound
            }
        }
        return nil
    }

    /// Why a job failed when its process died from a signal the app didn't
    /// send (#32), e.g. "The generation process crashed (signal 6: Abort trap)."
    nonisolated static func crashReason(_ process: String, signal: Int32) -> String {
        // macOS ends the description with the number: "Abort trap: 6".
        let name = String(cString: strsignal(signal))
            .replacingOccurrences(of: #":\s*\d+$"#, with: "", options: .regularExpression)
        return "\(process) crashed (signal \(signal): \(name)). Check the log."
    }

    /// The last `maxLines` lines of `log`. Per-chunk parsing (progress bars, status
    /// lines) only ever needs the tail; scanning the whole log per chunk is O(n²)
    /// over a run.
    nonisolated static func logTail(_ log: String, maxLines: Int = 5) -> String {
        var newlines = 0
        var idx = log.endIndex
        while idx > log.startIndex {
            let prev = log.index(before: idx)
            if log[prev] == "\n" {
                newlines += 1
                if newlines >= maxLines {
                    return String(log[idx...])
                }
            }
            idx = prev
        }
        return log
    }
}

/// Watches a stepwise-output directory and reports the newest complete PNG as soon as each
/// frame finishes writing. Owns the underlying `DispatchSource`s so a runner just keeps one
/// instance and calls ``start(dir:onLatest:)`` / ``stop()``.
///
/// Two events drive it, both edge-triggered (no polling):
///   - A **directory** vnode source fires when mflux creates the next frame's file. At that
///     point the new file is still partial, so the freshly-created frame is skipped by the
///     completeness check — but a directory event still means the *previous* frame is now done.
///   - A **per-file** vnode source watches the frame currently being written and fires on each
///     content write, so the moment its final bytes (the PNG `IEND` chunk) land we emit it.
///     Without this the directory vnode alone would never re-fire for in-place content writes,
///     leaving the preview ~1 step behind and the final frame only flashing at completion.
@MainActor
final class StepwiseWatcher {
    private var dirSource: (any DispatchSourceProtocol)?
    private var fileSource: (any DispatchSourceProtocol)?
    private var watchedFile: String?
    private var dir: URL?
    private var onLatest: ((String?) -> Void)?

    /// Starts watching `dir`. `onLatest` is invoked with the newest complete PNG path (or nil)
    /// immediately and whenever a frame finishes writing.
    func start(dir: URL, onLatest: @escaping (String?) -> Void) {
        stop()
        self.dir = dir
        self.onLatest = onLatest
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: .write, queue: .main
        )
        src.setEventHandler { [weak self] in self?.handleDirChange() }
        src.setCancelHandler { close(fd) }
        src.resume()
        dirSource = src
        handleDirChange() // pick up any pre-existing frames immediately
    }

    func stop() {
        dirSource?.cancel()
        dirSource = nil
        stopFileWatch()
        dir = nil
        onLatest = nil
    }

    /// A directory entry was added or removed (mflux created the next frame). Emit the newest
    /// finished frame, then attach a watcher to the frame still being written so we can emit it
    /// the instant it completes.
    private func handleDirChange() {
        guard let dir else { return }
        onLatest?(RunnerSupport.latestCompletePNG(in: dir))
        watchFrameInProgress(in: dir)
    }

    private func watchFrameInProgress(in dir: URL) {
        guard let newest = RunnerSupport.newestPNG(in: dir), newest != watchedFile else { return }
        if RunnerSupport.isPNGComplete(at: newest) {
            return
        } // already finished; nothing to wait on
        stopFileWatch()
        let fd = open(newest, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend], queue: .main
        )
        src.setEventHandler { [weak self] in self?.handleFrameWrite(path: newest) }
        src.setCancelHandler { close(fd) }
        src.resume()
        fileSource = src
        watchedFile = newest
        // Close the small window between the completeness check above and source registration:
        // the frame may have finished writing in between, with no further write event coming.
        handleFrameWrite(path: newest)
    }

    private func handleFrameWrite(path: String) {
        guard let dir, RunnerSupport.isPNGComplete(at: path) else { return }
        onLatest?(RunnerSupport.latestCompletePNG(in: dir))
        stopFileWatch() // frame done; the next directory event will re-arm for the following frame
    }

    private func stopFileWatch() {
        fileSource?.cancel()
        fileSource = nil
        watchedFile = nil
    }
}

/// A runner that reports how each job ended: the images a completed job saved
/// (the support nudge's count, spec §5), and every finish or failure for the
/// background signals.
protocol JobOutcomeReporting: AnyObject {
    var onImagesLanded: ((Int) -> Void)? { get set }
    var onJobFinished: ((JobFinish) -> Void)? { get set }
}

extension GeneratedJob {
    /// Gives the job a Generate press's seeds. A batch count of 2 or more rolls
    /// that many random seeds into one warm job (one process, model loaded once).
    /// Otherwise the typed-in seeds are used without repeats, and a single one is
    /// a plain single-seed run, since mflux adds `_seed_N` only for 2 or more.
    /// With neither, the job keeps its own seed. For a freshly built job: setting a
    /// single seed leaves `seeds` as it was.
    func applyBatchSeeds(count: Int, typed: [Int]) {
        if count > 1 {
            seeds = RunnerSupport.randomSeeds(count: count)
        } else if !typed.isEmpty {
            let distinct = RunnerSupport.distinctSeeds(typed)
            if distinct.count == 1 {
                seed = distinct[0]
            } else {
                seeds = distinct
            }
        }
    }
}
