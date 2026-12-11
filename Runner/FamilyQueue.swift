import Foundation

/// One family's queue as ``FamilyQueues`` sees it: whatever the family's job
/// type, the hand-off, Stop, retry and the landing handler loop over these.
@MainActor
protocol AnyFamilyQueue {
    var family: ModelFamily { get }
    var isRunning: Bool { get }
    var hasWaitingJobs: Bool { get }
    var activeJobID: UUID? { get }
    /// The running job, or nil when none runs.
    var activeJob: (any GeneratedJob)? { get }
    /// The jobs waiting behind the running one.
    var pendingCount: Int { get }
    /// The preview of the running job, or nil when none runs.
    var activePreview: PreviewState? { get }
    var history: JobHistoryFile { get }
    var landing: Landing? { get }
    /// Some job failed, so Retry All Failed has work.
    var hasFailedJobs: Bool { get }
    /// Some job completed, failed or was cancelled, so Remove Finished Jobs has work.
    var hasFinishedJobs: Bool { get }
    /// A Stop is waiting for the running job's step to end, so another press forces it.
    var isStopping: Bool { get }
    /// The running job's model weights coming down, or nil.
    var weightFetch: DownloadProgress? { get }

    func runNext(settings: AppSettings, coordinator: GenerationCoordinator, timing: TimingStore)
    func cancel()
    /// Cancels every job waiting in this queue; the running one goes on.
    func cancelPending()
    /// Puts `job` back at the front of this queue. False, and nothing changes,
    /// when `job` belongs to another family.
    func restart(_ job: any GeneratedJob) -> Bool
    /// Puts every failed job back in line, in list order. Starts nothing.
    func retryAllFailed()
    /// Removes every completed, failed and cancelled job, with its log.
    func removeFinishedJobs()
}

/// A family's job store and runner, typed by the family's runner spec.
/// A value: ``FamilyQueues`` is rebuilt on every body evaluation, and this
/// holds references only.
struct FamilyQueue<Spec: JobRunnerSpec>: AnyFamilyQueue
    where Spec.Job: QueueListedJob, Spec.Store: ProfileScopedJobStore, Spec.Store.PersistedJob == Spec.Job {
    let store: Spec.Store
    let runner: JobRunner<Spec>

    var family: ModelFamily {
        Spec.family
    }

    var isRunning: Bool {
        store.isRunning
    }

    var hasWaitingJobs: Bool {
        !store.pendingJobs.isEmpty
    }

    var activeJobID: UUID? {
        runner.activeJob?.id
    }

    var isStopping: Bool {
        runner.isStopping
    }

    var weightFetch: DownloadProgress? {
        runner.weightFetch
    }

    var activeJob: (any GeneratedJob)? {
        runner.activeJob
    }

    var pendingCount: Int {
        store.pendingJobs.count
    }

    var activePreview: PreviewState? {
        runner.activeJob.map { Spec.preview($0) }
    }

    var history: JobHistoryFile {
        store.history
    }

    var landing: Landing? {
        runner.landing
    }

    var hasFailedJobs: Bool {
        store.jobs.contains {
            if case .failed = $0.status {
                return true
            }
            return false
        }
    }

    var hasFinishedJobs: Bool {
        store.jobs.contains { $0.status.isTerminal }
    }

    func add(_ jobs: [Spec.Job]) {
        for job in jobs {
            store.add(job)
        }
    }

    func runNext(settings: AppSettings, coordinator: GenerationCoordinator, timing: TimingStore) {
        runner.runNext(in: store, settings: settings, coordinator: coordinator, timing: timing)
    }

    func cancel() {
        runner.cancel()
    }

    func cancelPending() {
        store.cancelAllPending()
    }

    func restart(_ job: any GeneratedJob) -> Bool {
        guard let job = job as? Spec.Job else { return false }
        store.restart(job)
        return true
    }

    func retryAllFailed() {
        store.retryAllFailed()
    }

    func removeFinishedJobs() {
        store.purgeTerminal()
    }
}
