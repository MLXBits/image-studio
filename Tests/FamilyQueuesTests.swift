import Foundation
@testable import MLXBits_Image_Studio
import Observation
import Testing

/// A queue that records what ``FamilyQueues`` asks of it, without a runner.
@MainActor
@Observable
private final class FakeQueue: AnyFamilyQueue {
    let family: ModelFamily
    var isRunning = false
    var hasWaitingJobs = false
    var activeJobID: UUID?
    var activePreview: PreviewState?
    var activeJob: (any GeneratedJob)?
    var pendingCount = 0
    var landing: Landing?
    let history = JobHistoryFile(fileName: "fake-jobs.json", directory: nil)
    /// The jobs ``restart(_:)`` claims as this queue's own.
    var ownJobs: Set<UUID> = []
    private(set) var runNextCalls = 0
    private(set) var cancelCalls = 0
    private(set) var cancelPendingCalls = 0
    /// Every call, in order, across all fakes that share it.
    var calls: CallLog?
    private(set) var restarted: [UUID] = []
    var hasFailedJobs = false
    var hasFinishedJobs = false
    var isStopping = false
    var weightFetch: DownloadProgress?
    private(set) var retryAllFailedCalls = 0
    private(set) var removeFinishedCalls = 0

    init(_ family: ModelFamily) {
        self.family = family
    }

    func runNext(settings _: AppSettings, coordinator _: GenerationCoordinator, timing _: TimingStore) {
        runNextCalls += 1
    }

    func cancel() {
        cancelCalls += 1
        calls?.entries.append("cancel \(family)")
    }

    func cancelPending() {
        cancelPendingCalls += 1
        calls?.entries.append("cancelPending \(family)")
    }

    func restart(_ job: any GeneratedJob) -> Bool {
        guard ownJobs.contains(job.id) else { return false }
        restarted.append(job.id)
        return true
    }

    func retryAllFailed() {
        retryAllFailedCalls += 1
        if hasFailedJobs {
            hasFailedJobs = false
            hasWaitingJobs = true
        }
    }

    func removeFinishedJobs() {
        removeFinishedCalls += 1
        hasFinishedJobs = false
    }
}

/// The order of calls across several ``FakeQueue``s.
@MainActor
private final class CallLog {
    var entries: [String] = []
}

/// ``FamilyQueues`` runs every family's queue through one list: the hand-off
/// follows run order, and nothing starts while any queue runs.
@Suite("Family queues")
@MainActor
struct FamilyQueuesTests {
    private let settings = AppSettings()

    private func queues(_ all: [FakeQueue]) -> FamilyQueues {
        FamilyQueues(
            all: all, settings: settings, coordinator: GenerationCoordinator(), timing: TimingStore(),
            driverController: MfluxDriverController(settings: settings)
        )
    }

    // MARK: - Hand-off

    @Test func pumpStartsTheFirstQueueInRunOrderWithWaitingJobs() {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        let seedVR2 = FakeQueue(.seedvr2)
        krea2.hasWaitingJobs = true
        seedVR2.hasWaitingJobs = true

        // Listed out of run order: the hand-off follows run order, not the list.
        queues([seedVR2, flux, krea2]).pump()

        #expect(flux.runNextCalls == 0)
        #expect(krea2.runNextCalls == 1)
        #expect(seedVR2.runNextCalls == 0)
    }

    @Test func pumpStartsNothingWhileAnyQueueRuns() {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        flux.hasWaitingJobs = true
        krea2.isRunning = true

        queues([flux, krea2]).pump()

        #expect(flux.runNextCalls == 0)
        #expect(krea2.runNextCalls == 0)
    }

    @Test func pumpStartsNothingWhenNoQueueWaits() {
        let flux = FakeQueue(.flux)
        queues([flux]).pump()
        #expect(flux.runNextCalls == 0)
    }

    // MARK: - Restart

    @Test func restartPutsAJobBackOnItsOwnQueueOnly() {
        let flux = FakeQueue(.flux)
        let seedVR2 = FakeQueue(.seedvr2)
        let job = SeedVR2Job(sourcePath: "/a.png")
        seedVR2.ownJobs = [job.id]

        queues([flux, seedVR2]).restart(job)

        #expect(flux.restarted.isEmpty)
        #expect(seedVR2.restarted == [job.id])
    }

    @Test func restartStartsTheRestartedJobWhenIdle() {
        let seedVR2 = FakeQueue(.seedvr2)
        let job = SeedVR2Job(sourcePath: "/a.png")
        seedVR2.ownJobs = [job.id]
        seedVR2.hasWaitingJobs = true

        queues([seedVR2]).restart(job)

        #expect(seedVR2.runNextCalls == 1)
    }

    /// A real queue only takes back a job of its own family.
    @Test func aFamilyQueueRestartsOnlyItsOwnFamilysJobs() {
        let store = SeedVR2JobStore()
        let queue = FamilyQueue(store: store, runner: SeedVR2JobRunner())
        let job = SeedVR2Job(sourcePath: "/a.png")
        job.status = .failed("boom")
        store.jobs = [job]

        #expect(!queue.restart(Krea2Job(prompt: "a heron")))
        #expect(queue.restart(job))
        #expect(job.status == .pending)
    }

    // MARK: - Generate menu

    /// The real queue reads its store: a failed job is retryable, and every
    /// finished one is removable, while a waiting one stays.
    @Test func aFamilyQueueRetriesAndRemovesFromItsStore() {
        let store = SeedVR2JobStore()
        let queue = FamilyQueue(store: store, runner: SeedVR2JobRunner())
        let failed = SeedVR2Job(sourcePath: "/a.png")
        failed.status = .failed("boom")
        let done = SeedVR2Job(sourcePath: "/b.png")
        done.status = .completed
        let waiting = SeedVR2Job(sourcePath: "/c.png")
        store.jobs = [failed, done, waiting]
        #expect(queue.hasFailedJobs)
        #expect(queue.hasFinishedJobs)

        queue.retryAllFailed()

        #expect(failed.status == .pending)
        #expect(!queue.hasFailedJobs)

        queue.removeFinishedJobs()

        #expect(store.jobs.map(\.id).sorted() == [failed.id, waiting.id].sorted())
        #expect(!queue.hasFinishedJobs)
    }

    /// Generate ▸ Retry All Failed works across families, then starts the
    /// first family in run order that has work.
    @Test func retryAllFailedRetriesEveryFamilyThenStartsOne() {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        krea2.hasFailedJobs = true
        let all = queues([flux, krea2])
        #expect(all.hasFailedJobs)

        all.retryAllFailed()

        #expect(flux.retryAllFailedCalls == 1)
        #expect(krea2.retryAllFailedCalls == 1)
        #expect(krea2.runNextCalls == 1)
        #expect(!all.hasFailedJobs)
    }

    @Test func retryAllFailedWaitsWhileAFamilyRuns() {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        flux.isRunning = true
        krea2.hasFailedJobs = true

        queues([flux, krea2]).retryAllFailed()

        // The gate hands off to Krea 2 once Flux's queue drains.
        #expect(krea2.runNextCalls == 0)
        #expect(krea2.hasWaitingJobs)
    }

    @Test func removeFinishedJobsClearsEveryFamily() {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        krea2.hasFinishedJobs = true
        let all = queues([flux, krea2])
        #expect(all.hasFinishedJobs)

        all.removeFinishedJobs()

        #expect(flux.removeFinishedCalls == 1)
        #expect(krea2.removeFinishedCalls == 1)
        #expect(!all.hasFinishedJobs)
    }

    /// HIG-W5-04: the preview's Stop turns into Force Stop, and its status
    /// into "Stopping…", from the running queue's state alone.
    @Test func stoppingAndWeightsComeFromTheRunningQueue() {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        flux.isStopping = true
        flux.weightFetch = DownloadProgress(bytes: 1, totalBytes: 2, elapsed: .zero)
        krea2.isRunning = true
        #expect(!queues([flux, krea2]).isStopping)
        #expect(queues([flux, krea2]).weightFetch == nil)

        krea2.isStopping = true
        krea2.weightFetch = DownloadProgress(bytes: 3, totalBytes: 4, elapsed: .zero)
        #expect(queues([flux, krea2]).isStopping)
        #expect(queues([flux, krea2]).weightFetch?.bytes == 3)
    }

    // MARK: - App-wide hand-off

    /// The hand-off lives in the app, not the main window, so it runs with
    /// the window closed.
    @Test func theHandOffStartsTheNextFamilyWhenTheRunningOneDrains() async {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        flux.isRunning = true
        krea2.hasWaitingJobs = true
        let handOff = QueueHandOff { queues([flux, krea2]) }
        #expect(krea2.runNextCalls == 0)

        flux.isRunning = false
        for _ in 0 ..< 10 {
            await Task.yield()
        }

        #expect(krea2.runNextCalls == 1)
        withExtendedLifetime(handOff) {}
    }

    @Test func theHandOffWaitsForARunToEnd() async {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        krea2.hasWaitingJobs = true
        let handOff = QueueHandOff { queues([flux, krea2]) }

        // A run starting is a change too, but nothing finished.
        flux.isRunning = true
        for _ in 0 ..< 10 {
            await Task.yield()
        }

        #expect(krea2.runNextCalls == 0)
        withExtendedLifetime(handOff) {}
    }

    // MARK: - Stop and aggregates

    /// The preview's and the Dock's Stop: each running job stops, and the
    /// pending jobs stay in line.
    @Test func stopRunningCancelsEveryQueueButLeavesPendingJobs() {
        let all = [FakeQueue(.flux), FakeQueue(.zimage), FakeQueue(.seedvr2)]
        queues(all).stopRunning()
        #expect(all.map(\.cancelCalls) == [1, 1, 1])
        #expect(all.map(\.cancelPendingCalls) == [0, 0, 0])
    }

    /// Generate ▸ Stop All (⌘.): every family's pending jobs are cancelled
    /// before any running job stops, so no hand-off starts the next one.
    @Test func stopAllCancelsEveryPendingJobThenEveryRunningJob() {
        let log = CallLog()
        let all = [FakeQueue(.flux), FakeQueue(.zimage)]
        for queue in all {
            queue.calls = log
        }

        queues(all).stopAll()

        #expect(log.entries == ["cancelPending flux", "cancelPending zimage", "cancel flux", "cancel zimage"])
    }

    /// The real queue cancels its store's pending jobs and nothing else.
    @Test func aFamilyQueueCancelsOnlyItsPendingJobs() {
        let store = SeedVR2JobStore()
        let queue = FamilyQueue(store: store, runner: SeedVR2JobRunner())
        let waiting = SeedVR2Job(sourcePath: "/a.png")
        let done = SeedVR2Job(sourcePath: "/b.png")
        done.status = .completed
        store.jobs = [waiting, done]

        queue.cancelPending()

        #expect(waiting.status == .cancelled)
        #expect(done.status == .completed)
        #expect(queue.pendingCount == 0)
    }

    @Test func anyRunningQueueMakesTheWholeSetRunning() {
        let flux = FakeQueue(.flux)
        let qwen21 = FakeQueue(.qwen21)
        let set = queues([flux, qwen21])
        #expect(!set.isAnyRunning)

        qwen21.isRunning = true

        #expect(set.isAnyRunning)
    }

    @Test func theActiveJobIsWhicheverQueueHasOne() {
        let flux = FakeQueue(.flux)
        let ideogram4 = FakeQueue(.ideogram4)
        let id = UUID()
        ideogram4.activeJobID = id

        #expect(queues([flux, ideogram4]).activeJobID == id)
    }

    /// The toolbar's queue label shows the one queue that runs.
    @Test func theRunningQueueIsTheOneThatRuns() {
        let flux = FakeQueue(.flux)
        let zimage = FakeQueue(.zimage)
        #expect(queues([flux, zimage]).runningQueue == nil)

        zimage.isRunning = true
        zimage.pendingCount = 3

        #expect(queues([flux, zimage]).runningQueue?.family == .zimage)
        #expect(queues([flux, zimage]).runningQueue?.pendingCount == 3)
    }

    @Test func landingsFollowQueueOrder() {
        let flux = FakeQueue(.flux)
        let krea2 = FakeQueue(.krea2)
        let landing = Landing(seq: 1, run: 1, firstPath: "/a.png")
        krea2.landing = landing

        #expect(queues([flux, krea2]).landings == [nil, landing])
    }
}
