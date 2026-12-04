import Accessibility
import AppKit
import UserNotifications

/// How a job ended, as a runner reports it to ``FinishNotifier``.
struct JobFinish: Equatable {
    enum Outcome: Equatable {
        /// `newestImage` is the last image the job saved: a click on the
        /// notification shows it.
        case completed(images: Int, newestImage: String?)
        /// The cause in a sentence (``FailureSummary/notificationBody(message:log:)``),
        /// and the images a batch saved before it failed.
        case failed(summary: String, images: Int)
    }

    let family: ModelFamily
    let outcome: Outcome
}

/// What finished while the app was in the background, since it was last in
/// front: the one notification sums it up (HIG-W5-15).
struct FinishTally: Equatable {
    private(set) var jobs = 0
    private(set) var imagesSaved = 0
    private(set) var jobsFailed = 0
    /// The last image a job saved, for a click on the notification.
    private(set) var newestImage: String?
    /// The family of the last job that failed, whose queue a click opens.
    private(set) var failedFamily: ModelFamily?

    mutating func record(_ finish: JobFinish) {
        jobs += 1
        switch finish.outcome {
        case let .completed(images, newest):
            imagesSaved += images
            newestImage = newest ?? newestImage
        case let .failed(_, images):
            imagesSaved += images
            jobsFailed += 1
            failedFamily = finish.family
        }
    }
}

/// The notification for the jobs that finished in the background. There is
/// only ever one: each finish replaces it (HIG-W5-15).
struct FinishNote: Equatable {
    /// What a click on the notification opens.
    enum Target: Equatable {
        /// The main window, with this image selected.
        case image(String)
        /// The main window, with this family's queue, which holds a failed job.
        case queue(ModelFamily)
    }

    let title: String
    let body: String
    /// A sound and a banner: the queue is empty, or the first job failed since
    /// the app was in front. Otherwise the update is passive, and only replaces
    /// the text in Notification Center: a run of failures sounds once.
    let isAlerting: Bool
    let target: Target?
}

/// Signals that reach the user while the app is in the background: the
/// notification, and a dock bounce on a failure. In front, a finish is spoken
/// to VoiceOver instead. The Dock icon's progress bar is ``DockProgressTile``.
enum BackgroundSignals {
    /// The notification after `finish`, which `tally` already counts.
    /// `imagesQueued` is what every queue has still to make.
    static func note(for finish: JobFinish, tally: FinishTally, imagesQueued: Int) -> FinishNote {
        let family = finish.family.displayName
        let target: FinishNote.Target? = tally.failedFamily.map { .queue($0) } ?? tally.newestImage.map { .image($0) }
        let queueEmpty = imagesQueued == 0
        if case let .failed(summary, _) = finish.outcome {
            // A short cause and where to look, never a raw Python exception line (HIG-W5-09).
            // The last job sums up the queue, when there is more to say than the
            // failure: other jobs, or images this batch saved first.
            let sumsUp = queueEmpty && (tally.jobs > 1 || tally.imagesSaved > 0)
            let body = sumsUp ? summary + " " + results(tally) : summary
            return FinishNote(
                title: String(localized: "\(family) failed", comment: "Job-failed notification title: a model family"),
                body: body, isAlerting: queueEmpty || tally.jobsFailed == 1, target: target
            )
        }
        let title = queueEmpty && tally.jobs > 1
            ? String(localized: "Queue finished", comment: "Notification title: every queued job has finished")
            : String(localized: "\(family) finished", comment: "Job-finish notification title: a model family")
        var body = results(tally)
        if !queueEmpty {
            body += " " + String(localized: "\(imagesQueued) images to go.", comment: "Job-finish notification: images still queued")
        }
        return FinishNote(title: title, body: body, isAlerting: queueEmpty, target: target)
    }

    /// The images saved and the jobs failed since the app was last in front.
    static func results(_ tally: FinishTally) -> String {
        var parts: [String] = []
        if tally.imagesSaved > 0 {
            parts.append(String(localized: "\(tally.imagesSaved) images saved.", comment: "Job-finish notification: images saved"))
        }
        if tally.jobsFailed > 0 {
            parts.append(String(localized: "\(tally.jobsFailed) jobs failed.", comment: "Job-finish notification: jobs that failed"))
        }
        guard !parts.isEmpty else {
            return String(localized: "The job finished.", comment: "Job-finish notification: no image count")
        }
        return parts.joined(separator: " ")
    }

    /// The images a job has still to make: one per batch seed (one for a
    /// single-seed job), less those that have landed.
    static func imagesLeft(seedCount: Int, landed: Int) -> Int {
        max(max(seedCount, 1) - landed, 0)
    }

    /// The images one family's queue has still to make: each pending job's
    /// batch, plus what the running job has yet to land.
    static func imagesLeft<Job: GeneratedJob>(pending: [Job], running: Job?) -> Int {
        let waiting = pending.reduce(0) { total, job in
            total + imagesLeft(seedCount: job.seeds.count, landed: 0)
        }
        guard let running else { return waiting }
        return waiting + imagesLeft(seedCount: running.seeds.count, landed: running.completedSeedsInBatch)
    }
}

/// Posts the notification when jobs finish in the background, and keeps its
/// tally. Owned by the app, not a window: jobs keep running with the main
/// window closed.
final class FinishNotifier {
    /// Every notification shares this identifier, so each one replaces the last.
    nonisolated static let requestID = "MLXBitsImageStudio.jobsFinished"

    private let imagesQueued: () -> Int
    private var tally = FinishTally()
    private var activation: NSObjectProtocol?
    /// The latest post. Each waits for the one before, so a burst of finishes
    /// can't land out of order and leave an older note showing.
    private var posting: Task<Void, Never>?
    /// Counts the times the app came to the front. A post queued before the
    /// latest one is stale, and is dropped, or removed if it already landed.
    private var activations = 0

    /// `imagesQueued` counts the pending jobs' images: when a runner reports a
    /// finish, its own job is no longer pending.
    init(imagesQueued: @escaping () -> Int) {
        self.imagesQueued = imagesQueued
        // Back in front, the person has seen the window: the note goes, and the
        // next one starts a new tally.
        activation = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tally = FinishTally()
                self?.activations += 1
            }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.requestID])
        }
    }

    /// In front, VoiceOver says it: the window already shows it. In the
    /// background, the notification is replaced, and an alerting failure
    /// bounces the dock icon once.
    func jobFinished(_ finish: JobFinish) {
        guard !NSApp.isActive else {
            var single = FinishTally()
            single.record(finish)
            let note = BackgroundSignals.note(for: finish, tally: single, imagesQueued: imagesQueued())
            AccessibilityNotification.Announcement(
                String(localized: "\(note.title). \(note.body)", comment: "VoiceOver: a job finished; its title, then its detail")
            ).post()
            return
        }
        tally.record(finish)
        let note = BackgroundSignals.note(for: finish, tally: tally, imagesQueued: imagesQueued())
        if case .failed = finish.outcome, note.isAlerting {
            NSApp.requestUserAttention(.informationalRequest)
        }
        guard NotificationPermission.isEnabled else { return }
        post(note)
    }

    private func post(_ note: FinishNote) {
        let content = UNMutableNotificationContent()
        content.title = note.title
        content.body = note.body
        content.sound = note.isAlerting ? .default : nil
        content.interruptionLevel = note.isAlerting ? .active : .passive
        content.userInfo = NotificationTarget.userInfo(for: note.target)
        let request = UNNotificationRequest(identifier: Self.requestID, content: content, trigger: nil)
        let generation = activations
        posting = Task { [weak self, previous = posting] in
            await previous?.value
            // Never asks from here: the system prompt belongs in front, at a
            // Generate press or the Settings toggle (HIG-W5-14).
            guard await NotificationPermission.isAllowed(), self?.activations == generation else { return }
            let center = UNUserNotificationCenter.current()
            try? await center.add(request)
            // The app came to the front while the post was on its way.
            if self?.activations != generation {
                center.removeDeliveredNotifications(withIdentifiers: [Self.requestID])
            }
        }
    }
}
