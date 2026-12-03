import Foundation

/// What a failure alert says (HIG-W4-13): a title that names what didn't
/// happen, a message that says why and what to do next, and the files it is
/// about, which the alert offers to show in Finder. The message never repeats
/// the title, and a path goes in `files`, not in the text.
nonisolated struct AppAlert: Equatable, Sendable {
    /// What a failed save of app state means for the user: nothing is lost yet.
    static let keptUntilQuit = String(
        localized: "The change works until you quit, but won't be there next time.",
        comment: "Alert message after a failed save of settings or the LoRA library"
    )

    /// The same for a profile's own state, which a profile switch also drops.
    static let keptUntilSwitch = String(
        localized: "The change works until you quit or switch profiles, but won't be there next time.",
        comment: "Alert message after a failed save of a profile"
    )

    /// The system's account of `error` as a sentence, or nothing when it is only
    /// the generic "couldn't be completed" line, which adds nothing to a title.
    static func reason(_ error: Error) -> String? {
        let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGeneric(error) else { return nil }
        return text.last.map { ".!?".contains($0) } == true ? text : text + "."
    }

    /// A failed save of app state: `title` names what, `error` says why, and
    /// `kept` how long the change lasts.
    static func saveFailed(_ title: String, error: Error, kept: String = keptUntilQuit) -> Self {
        Self(title: title, message: sentences(reason(error), kept), cause: causeKey(error))
    }

    /// `parts` that aren't nil or empty, as one paragraph.
    static func sentences(_ parts: String?...) -> String {
        parts.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// The error's domain and code: two saves that fail for the same reason
    /// share it, though each message names its own file.
    static func causeKey(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain)#\(ns.code)"
    }

    /// An NSError with no description of its own: Foundation then makes one up
    /// from the domain and code ("The operation couldn't be completed. (… error 4.)").
    private static func isGeneric(_ error: Error) -> Bool {
        if error is LocalizedError {
            return false
        }
        let ns = error as NSError
        return ns.userInfo[NSLocalizedDescriptionKey] == nil
            && ns.localizedFailureReason == nil
            && ![NSCocoaErrorDomain, NSPOSIXErrorDomain, NSURLErrorDomain].contains(ns.domain)
    }

    /// A fragment in title case: "Couldn't Save the Queue".
    let title: String
    /// Whole sentences: the cause, then the next step.
    let message: String
    /// The files or folders the failure is about, for Show in Finder.
    var files: [URL]
    /// What went wrong, as ``causeKey(_:)`` gives it: dismissing an alert also
    /// dismisses others with the same cause, but never one with another.
    var cause: String?

    init(title: String, message: String, files: [URL] = [], cause: String? = nil) {
        self.title = title
        self.message = message
        self.files = files
        self.cause = cause
    }

    /// Whether dismissing `self` also dismisses `other`: the same alert, or the same cause.
    func covers(_ other: Self) -> Bool {
        self == other || (cause != nil && cause == other.cause)
    }
}

/// A save that runs again on every change, and so can fail again and again,
/// alerts once per run of failures: the first failure after a save that
/// worked shows ``alert``; dismissing it keeps it away until a save works and
/// a later one fails (HIG-W5-11). A save that works also takes a showing alert away.
nonisolated struct SaveFailure: Equatable, Sendable {
    private var shown: AppAlert?
    /// The latest failure's alert, for Details… while saves keep failing.
    private var latest: AppAlert?
    private var failing = false

    /// The alert to show. Setting nil dismisses it; nothing else can be set here.
    var alert: AppAlert? {
        get { shown }
        set {
            if newValue == nil {
                shown = nil
            }
        }
    }

    /// Whether the last save failed.
    var isFailing: Bool {
        failing
    }

    mutating func succeeded() {
        failing = false
        shown = nil
        latest = nil
    }

    mutating func failed(_ alert: AppAlert) {
        if !failing {
            shown = alert
        }
        latest = alert
        failing = true
    }

    /// The saves now go to another file (a profile switch): its first failure
    /// alerts, and the old file's failures no longer count. An alert already
    /// showing stays, since it may be the old file's last save failing.
    mutating func retargeted() {
        failing = false
        latest = nil
    }

    /// Dismisses the alert when `dismissed` covers it (``AppAlert/covers(_:)``).
    mutating func dismiss(_ dismissed: AppAlert) {
        if let shown, dismissed.covers(shown) {
            self.shown = nil
        }
    }

    /// Shows the latest failure's alert again, while saves are still failing.
    mutating func reopen() {
        if failing {
            shown = latest
        }
    }
}

/// An error whose description is a plain sentence, with the raw output behind
/// it (a traceback, the model's reply) kept apart for a Details disclosure
/// (HIG-W8-15).
nonisolated protocol DetailedError: LocalizedError {
    var detail: String? { get }
}

/// A failure shown inline: the sentence, and the raw output when there is one.
nonisolated struct ErrorReport: Equatable, Sendable {
    let message: String
    var detail: String?

    init(message: String, detail: String? = nil) {
        self.message = message
        self.detail = detail
    }

    init(_ error: Error) {
        message = error.localizedDescription
        detail = (error as? DetailedError)?.detail
    }
}
