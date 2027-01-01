import Foundation

/// A job an ``UpscaleJobStore`` keeps: one image in, one image out.
protocol UpscaleStoredJob: QueueListedJob, Codable {
    /// The file in the profile's data folder. It is on disk: never change one.
    static var historyFileName: String { get }
    /// Absolute path to the source image.
    var sourcePath: String { get }
}

extension UpscaleStoredJob {
    /// An upscale has no prompt: its source image's file name.
    var queueTitle: String {
        let name = (sourcePath as NSString).lastPathComponent
        return name.isEmpty ? "(upscale)" : name
    }

    /// Zero until the runner reports the upscale's steps.
    var steps: Int {
        0
    }
}

/// One upscaler's queue, persisted per profile. Queue operations come from the
/// ``QueueListedJob`` store extension. Single-output only — there is no multi-seed
/// fan-out, so ``expandBatchJob(_:)`` is a no-op (the shared ``JobRunner`` engine
/// only calls it for jobs with a non-empty `seeds`, which an upscale never has).
@Observable
@MainActor
final class UpscaleJobStore<Job: UpscaleStoredJob>: @MainActor ProfileScopedJobStore {
    static var interruptedMessage: String {
        "Interrupted — app was quit during upscale"
    }

    @ObservationIgnored let history = JobHistoryFile(fileName: Job.historyFileName, directory: nil)

    var jobs: [Job] = []
    var isRunning: Bool = false

    /// No-op: upscale jobs are single-output, so the engine never fans them out.
    func expandBatchJob(_: Job) {}
}

extension UpscaleJobStore: @MainActor GenerationJobStore {}

typealias SeedVR2JobStore = UpscaleJobStore<SeedVR2Job>
typealias KandinskyJobStore = UpscaleJobStore<KandinskyJob>

extension SeedVR2Job: @MainActor UpscaleStoredJob {
    static let historyFileName = "seedvr2-jobs.json"
}

extension KandinskyJob: @MainActor UpscaleStoredJob {
    static let historyFileName = "kandinsky-jobs.json"
}
