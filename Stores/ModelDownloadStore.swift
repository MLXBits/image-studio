import Foundation

enum ModelDownloadError: LocalizedError, Equatable {
    case failed(repo: String, detail: String)

    var errorDescription: String? {
        switch self {
        case let .failed(repo, detail):
            "Couldn't download \(repo). \(detail)"
        }
    }
}

/// Model downloads the app owns, not a panel (#18).
///
/// The Scenario Generator and the Ideogram caption tool fetch their local Gemma
/// model here before running it. Closing the panel, or cancelling the
/// generation, stops the wait but not the download, and the panels show what
/// has landed so far.
@Observable
final class ModelDownloadStore {
    /// Fetches one Hugging Face repo into the cache. Swapped out in tests.
    typealias Fetch = @MainActor (_ repo: String, _ settings: AppSettings) async throws -> Void

    struct Download: Equatable {
        let startedAt: Date
        /// The repo's cache folder when the download started: the models
        /// folder can change while it runs.
        let folder: URL
        var bytesOnDisk: Int64 = 0
    }

    /// A fetch is of one repo into one cache folder: after the models folder
    /// changes, a repo fetched into the old one is fetched again.
    private struct Key: Hashable {
        let repo: String
        let hubDir: URL
    }

    /// `hf download <repo>` through the bundled toolchain, in a process of its own.
    private static let hfDownload: Fetch = { repo, settings in
        let hubDir = settings.hfHubDir
        await Task.detached(priority: .utility) { removeAbandonedPartials(repo: repo, hubDir: hubDir) }.value
        try Task.checkCancellation()
        let hf = try settings.toolchain.command(.hf)
        let process = Process()
        process.executableURL = hf.executableURL
        process.arguments = hf.arguments + ["download", repo]
        process.environment = settings.buildEnvironment()
        process.standardOutput = FileHandle.nullDevice
        // stderr goes to a file: hf's progress bars would fill a pipe nobody reads.
        let errorLog = FileManager.default.temporaryDirectory
            .appendingPathComponent("hf-download-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: errorLog.path, contents: nil)
        let errorHandle = try FileHandle(forWritingTo: errorLog)
        process.standardError = errorHandle
        defer {
            try? errorHandle.close()
            try? FileManager.default.removeItem(at: errorLog)
        }
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                    // Cancelled before the launch: onCancel found nothing to stop.
                    if Task.isCancelled {
                        process.stopGracefully()
                    }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            process.stopGracefully()
        }
        try Task.checkCancellation()
        guard status == 0 else {
            let tail = (try? String(contentsOf: errorLog, encoding: .utf8)).map { String($0.suffix(600)) } ?? ""
            throw ModelDownloadError.failed(repo: repo, detail: tail.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Whether a local run of `model` needs it fetched first: a Hugging Face
    /// repo ID, while online.
    static func needsFetch(_ model: String, offline: Bool) -> Bool {
        !offline && !FileAccessPath.isLocal(model) && model.contains("/")
    }

    /// `models--org--name` under the hub cache.
    nonisolated static func cacheFolder(repo: String, hubDir: URL) -> URL {
        hubDir.appendingPathComponent("models--" + repo.replacingOccurrences(of: "/", with: "--"), isDirectory: true)
    }

    /// Bytes in the repo's blobs folder, `.incomplete` files included.
    static func bytesOnDisk(repo: String, hubDir: URL) -> Int64 {
        blobBytes(in: cacheFolder(repo: repo, hubDir: hubDir))
    }

    /// Bytes in a `models--…` folder's `blobs/`, following links (#19).
    /// huggingface_hub 2.x keeps each file once in a store shared by all repos
    /// and links it from here, and a link's own size is a few bytes.
    nonisolated static func blobBytes(in repoFolder: URL) -> Int64 {
        let blobs = repoFolder.appendingPathComponent("blobs", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? []
        return entries.reduce(0) { total, entry in
            let size = try? entry.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize
            return total + Int64(size ?? 0)
        }
    }

    /// The bytes of the files hf is writing into a `models--…` folder now: its
    /// `.incomplete` blobs, which a cancel deletes.
    nonisolated static func partialBytes(in repoFolder: URL) -> Int64 {
        let blobs = repoFolder.appendingPathComponent("blobs", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: blobs, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        return entries.filter { $0.pathExtension == "incomplete" }.reduce(0) { total, entry in
            total + Int64((try? entry.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// A `models--…` folder's bytes, as ``blobBytes(in:)``, and whether hf is
    /// writing a file into it now: a `.incomplete` blob.
    nonisolated static func blobStatus(in repoFolder: URL) -> (bytes: Int64, fetching: Bool) {
        let blobs = repoFolder.appendingPathComponent("blobs", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? []
        return (blobBytes(in: repoFolder), entries.contains { $0.pathExtension == "incomplete" })
    }

    /// Whether a complete snapshot of the repo is already cached, so a failed
    /// fetch (offline, Hub down) can still run it. An interrupted download
    /// leaves a snapshot without all its weights, which doesn't count.
    static func hasCachedWeights(repo: String, hubDir: URL) -> Bool {
        let snapshots = cacheFolder(repo: repo, hubDir: hubDir).appendingPathComponent("snapshots", isDirectory: true)
        let revisions = (try? FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? []
        return revisions.contains { hasWeights($0) }
    }

    /// Every shard the snapshot's index lists, or a `.safetensors` file when
    /// there's no index. `fileExists` follows hf's links, so a link to a blob
    /// that never landed doesn't count.
    private static func hasWeights(_ snapshot: URL) -> Bool {
        let present = ((try? FileManager.default.contentsOfDirectory(atPath: snapshot.path)) ?? [])
            .filter { FileManager.default.fileExists(atPath: snapshot.appendingPathComponent($0).path) }
        let index = snapshot.appendingPathComponent("model.safetensors.index.json")
        if let data = try? Data(contentsOf: index),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let shards = json["weight_map"] as? [String: String] {
            return Set(shards.values).isSubset(of: present)
        }
        return present.contains { $0.hasSuffix(".safetensors") }
    }

    /// Deletes the repo's `.incomplete` files that no download is writing.
    /// hf names each attempt's partial `<etag>.<random>.incomplete`, so a retry
    /// never resumes one, and a download killed before Python could clean up
    /// leaves it behind. hf holds `.locks/<repo folder>/<etag>.lock` while it
    /// downloads that blob, so a partial whose lock is free is abandoned.
    /// (`hf cache prune` deletes live partials too, and old revisions.)
    nonisolated static func removeAbandonedPartials(repo: String, hubDir: URL) {
        removeAbandonedPartials(in: cacheFolder(repo: repo, hubDir: hubDir), hubDir: hubDir)
    }

    /// The same, for every repo in the cache: partials from a force quit, a
    /// crash, or an mflux run that fetched its own weights.
    nonisolated static func removeAbandonedPartials(hubDir: URL) {
        let repos = (try? FileManager.default.contentsOfDirectory(
            at: hubDir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        for repo in repos {
            removeAbandonedPartials(in: repo, hubDir: hubDir)
        }
    }

    nonisolated private static func removeAbandonedPartials(in repoFolder: URL, hubDir: URL) {
        let blobs = repoFolder.appendingPathComponent("blobs", isDirectory: true)
        let locks = hubDir.appendingPathComponent(".locks/\(repoFolder.lastPathComponent)", isDirectory: true)
        let partials = ((try? FileManager.default.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "incomplete" }
        for partial in partials {
            let etag = partial.lastPathComponent.prefix { $0 != "." }
            whileHoldingFreeLock(locks.appendingPathComponent("\(etag).lock")) {
                try? FileManager.default.removeItem(at: partial)
            }
        }
    }

    /// Runs `body` holding `lock`'s flock, when no other process holds it. A
    /// missing lock file is free; one we can't open is not.
    nonisolated private static func whileHoldingFreeLock(_ lock: URL, _ body: () -> Void) {
        let fd = open(lock.path, O_RDONLY)
        guard fd >= 0 else {
            if errno == ENOENT {
                body()
            }
            return
        }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return }
        body()
        flock(fd, LOCK_UN)
    }

    /// Repos downloading now, with how much has landed.
    private(set) var active: [String: Download] = [:]
    /// Each repo's download size, once the Hub has said (HIG-W5-01, HIG-W9-14).
    private(set) var sizes: [String: Int64] = [:]

    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let sizeLookup: HubRepoSize.Lookup
    /// Repos whose size is being looked up now, or couldn't be this launch.
    /// A failed lookup isn't repeated: each one starts a Python process.
    @ObservationIgnored private var sizing: Set<String> = []
    @ObservationIgnored private var tasks: [Key: Task<Void, Never>] = [:]
    @ObservationIgnored private var failures: [Key: Error] = [:]
    /// Repos fetched this launch, which aren't fetched again.
    @ObservationIgnored private var ready: Set<Key> = []

    init(fetch: Fetch? = nil, sizeLookup: HubRepoSize.Lookup? = nil) {
        self.fetch = fetch ?? Self.hfDownload
        self.sizeLookup = sizeLookup ?? HubRepoSize.hf
    }

    /// Asks the Hub how big `repo` is, for a repo a local run would fetch.
    /// Once per launch: later calls do nothing, whatever the answer was.
    func lookUpSize(of repo: String, settings: AppSettings) async {
        guard Self.needsFetch(repo, offline: settings.hfOffline), sizes[repo] == nil, !sizing.contains(repo) else { return }
        sizing.insert(repo)
        if let bytes = await sizeLookup(HFDownloadSpec(repo: repo, revision: nil, include: []), settings) {
            sizes[repo] = bytes
        }
    }

    /// What `repo`'s download shows while it runs, or nil when none runs.
    func meter(for repo: String) -> DownloadMeter? {
        guard let download = active[repo] else { return nil }
        let folder = download.folder
        return DownloadMeter(
            startedAt: download.startedAt,
            bytes: { [weak self] in self?.active[repo]?.bytesOnDisk ?? 0 },
            partialBytes: { Self.partialBytes(in: folder) },
            totalBytes: sizes[repo]
        )
    }

    /// Returns once `model` is in the cache. That's at once for a local path,
    /// in offline mode, or for a repo already fetched this launch. Otherwise it
    /// starts the download, or joins one in progress, and waits. Cancelling the
    /// caller ends the wait; the download carries on.
    func ensureAvailable(_ model: String, settings: AppSettings) async throws {
        let key = Key(repo: model, hubDir: settings.hfHubDir)
        guard Self.needsFetch(model, offline: settings.hfOffline), !ready.contains(key) else { return }
        if tasks[key] == nil {
            start(key, settings: settings)
        }
        while tasks[key] != nil {
            try await Task.sleep(for: .milliseconds(200))
        }
        if let error = failures[key] {
            throw error
        }
    }

    /// Stops a download (the status row's Stop button).
    func cancel(_ repo: String) {
        for (key, task) in tasks where key.repo == repo {
            task.cancel()
        }
    }

    /// Drops the "fetched this launch" mark for `repo`, so the next ``ensureAvailable(_:settings:)``
    /// fetches again (after the Models window deletes it).
    func forget(_ repo: String) {
        ready = ready.filter { $0.repo != repo }
    }

    private func start(_ key: Key, settings: AppSettings) {
        let (repo, hubDir) = (key.repo, key.hubDir)
        failures[key] = nil
        let folder = Self.cacheFolder(repo: repo, hubDir: hubDir)
        active[repo] = Download(startedAt: Date(), folder: folder)
        let poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.active[repo]?.bytesOnDisk = Self.blobBytes(in: folder)
            }
        }
        tasks[key] = Task { [weak self] in
            do {
                try await self?.fetch(repo, settings)
                self?.ready.insert(key)
            } catch {
                if !(error is CancellationError), Self.hasCachedWeights(repo: repo, hubDir: hubDir) {
                    self?.ready.insert(key)
                } else {
                    self?.failures[key] = error
                }
            }
            poll.cancel()
            self?.active[repo] = nil
            self?.tasks[key] = nil
        }
    }
}

extension Process {
    /// Stops a Python tool so its cleanup runs: SIGINT first (hf then deletes
    /// its partial download; SIGTERM would kill it before that), then SIGTERM
    /// if it's still running after `grace`.
    nonisolated func stopGracefully(grace: Duration = .seconds(5)) {
        guard isRunning else { return }
        interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + grace / .seconds(1)) { [self] in
            if isRunning {
                terminate()
            }
        }
    }
}

extension AppSettings {
    static let defaultGemmaModel = "mlx-community/gemma-3-12b-it-8bit"

    /// The Gemma model local runs use: the setting, or the default when it's empty.
    var gemmaModel: String {
        ((gemmaModelPath.isEmpty ? Self.defaultGemmaModel : gemmaModelPath) as NSString).expandingTildeInPath
    }
}
