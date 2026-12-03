import Accessibility
import AppKit
import UserNotifications

/// How a job ended, as a runner reports it to ``BackgroundSignals``.
struct JobFinish: Equatable {
    enum Outcome: Equatable {
        case completed(images: Int)
        /// The cause in a sentence (``FailureSummary/notificationBody(message:log:)``).
        case failed(summary: String)
    }

    let family: ModelFamily
    let outcome: Outcome
}

/// Signals that reach the user while the app is in the background: a
/// notification when a job finishes or fails, a dock bounce on a failure, and
/// the images still to make on the dock icon. In front, a finish is spoken to
/// VoiceOver instead.
enum BackgroundSignals {
    /// The notification's title and body for a finished job.
    static func content(for finish: JobFinish) -> (title: String, body: String) {
        let family = finish.family.displayName
        switch finish.outcome {
        case let .completed(images):
            let body = images == 0
                ? String(localized: "The job finished.", comment: "Job-finish notification: no image count")
                : String(localized: "\(images) images saved.", comment: "Job-finish notification: images saved")
            return (String(localized: "\(family) finished", comment: "Job-finish notification title: a model family"), body)
        case let .failed(summary):
            // A short cause and where to look, never a raw Python exception line (HIG-W5-09).
            return (String(localized: "\(family) failed", comment: "Job-failed notification title: a model family"), summary)
        }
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

    /// The dock badge for the images still to make across the queue: none when empty.
    static func badgeLabel(imagesLeft: Int) -> String? {
        imagesLeft > 0 ? String(imagesLeft) : nil
    }

    static func showImagesLeft(_ count: Int) {
        NSApp.dockTile.badgeLabel = badgeLabel(imagesLeft: count)
    }

    /// Posts a notification when the app is not frontmost, and bounces the dock
    /// icon once when the job failed. In front, the window already shows it, and
    /// VoiceOver says it.
    static func jobFinished(_ finish: JobFinish) {
        guard !NSApp.isActive else {
            let text = content(for: finish)
            AccessibilityNotification.Announcement(
                String(localized: "\(text.title). \(text.body)", comment: "VoiceOver: a job finished; its title, then its detail")
            ).post()
            return
        }
        if case .failed = finish.outcome {
            NSApp.requestUserAttention(.informationalRequest)
        }
        post(content(for: finish))
    }

    private static func post(_ text: (title: String, body: String)) {
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        Task {
            // Every post waits for permission. Only the first ask prompts; after
            // that the system returns the saved answer. A refusal drops the post.
            // `.badge` too: once the app asks for notifications, macOS shows the
            // dock badge (the queue count) only when badges are allowed.
            guard await (try? center.requestAuthorization(options: [.alert, .sound, .badge])) == true
            else { return }
            try? await center.add(request)
        }
    }
}

/// Keeps the dock badge on the images still to make. Owned by the app, not a
/// window: jobs keep running with the main window closed, and the badge keeps
/// counting them down.
final class DockBadge {
    private let imagesLeft: () -> Int

    /// `imagesLeft` reads observable queue state; the badge follows its changes.
    /// Built in `App.init`, before `NSApp` exists, so the first update waits
    /// for the app to run.
    init(imagesLeft: @escaping () -> Int) {
        self.imagesLeft = imagesLeft
        Task { @MainActor [weak self] in self?.update() }
    }

    private func update() {
        // Not up yet: the dock tile belongs to `NSApp`. Try again next turn.
        guard NSApp != nil else {
            Task { @MainActor [weak self] in self?.update() }
            return
        }
        let count = withObservationTracking {
            imagesLeft()
        } onChange: { [weak self] in
            // Fires once, before the change lands: read it on the next turn, then track again.
            Task { @MainActor in self?.update() }
        }
        BackgroundSignals.showImagesLeft(count)
    }
}
