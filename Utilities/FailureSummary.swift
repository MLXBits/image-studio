import Foundation

/// Reads a failed job's message and log for the failed-job view and the
/// failure notification: the cause in plain sentences when it is a known one,
/// the raw one-line summary, and whether it was a gated Hugging Face repo.
nonisolated enum FailureSummary {
    /// What made a run fail, when it is a cause people can act on (HIG-W5-09).
    enum Cause: Equatable {
        case outOfMemory
        case diskFull
        case offlineMode
        case network
        /// The repo doesn't exist, or is private to someone else.
        case repoNotFound
        case gatedRepo
        case damagedWeights
        case lora
    }

    private static let diskFullMarkers = ["No space left on device", "[Errno 28]", "ENOSPC"]
    /// `HF_HUB_OFFLINE=1` with the model not in the cache: huggingface_hub's
    /// `OfflineModeIsEnabled`, or its cache miss "outgoing traffic has been disabled".
    private static let offlineMarkers = ["OfflineModeIsEnabled", "outgoing traffic has been disabled"]
    private static let networkMarkers = [
        "ConnectionError", "MaxRetryError", "NameResolutionError", "Failed to resolve",
        "Temporary failure in name resolution", "nodename nor servname provided",
        "Network is unreachable", "ConnectTimeout", "ReadTimeout", "Connection reset by peer",
        "LocalEntryNotFoundError",
    ]
    private static let repoNotFoundMarkers = ["RepositoryNotFoundError", "Repository Not Found"]
    private static let damagedWeightsMarkers = [
        "SafetensorError", "Error while deserializing header", "HeaderTooLarge", "MetadataIncompleteBuffer",
    ]

    private static let gatedMarkers = [
        "private or gated repo", "GatedRepoError", "is restricted", "403 Client Error", "401 Client Error",
    ]
    /// This Mac running out of memory under MLX: Metal's abort (`[METAL] Command buffer
    /// execution failed: Insufficient Memory (00000008:kIOGPUCommandBufferCallbackErrorOutOfMemory)`)
    /// and MLX's refused allocation (`[metal::malloc] Attempting to allocate … greater than the
    /// maximum allowed buffer size`). Not CUDA's: that is a ComfyUI server's memory, not this Mac's.
    private static let outOfMemoryMarkers = [
        "kIOGPUCommandBufferCallbackErrorOutOfMemory", "[metal::malloc]",
    ]
    static let outOfMemoryLine = String(
        localized: """
        Out of memory — this model needs more unified memory than is free. \
        Try Low RAM mode, a lower precision or a smaller size, or quit other apps.
        """,
        comment: "Failed run: the cause and the next step"
    )

    /// What ran out of memory, in words, when the job did; else the last Python
    /// exception line in the log (`ValueError: …`), which names the real cause;
    /// otherwise the first line of the message; otherwise the last non-empty log line.
    static func line(message: String, log: String) -> String {
        if isOutOfMemory(message: message, log: log) {
            return outOfMemoryLine
        }
        if let exception = exceptionLine(log) {
            return exception
        }
        let firstMessageLine = message.split(whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if !firstMessageLine.isEmpty {
            return firstMessageLine
        }
        return logLines(log).last ?? "Unknown error"
    }

    private static func logLines(_ log: String) -> [String] {
        log.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The last Python exception line in the log, which names the real cause.
    private static func exceptionLine(_ log: String) -> String? {
        logLines(log).last { isExceptionLine($0) }
    }

    /// The cause, when the message or log shows one this knows; nil otherwise.
    /// The order matters: a gated repo's 401 also reads as a missing repo, and a
    /// network failure in offline mode is the mode, not the network.
    static func cause(message: String, log: String) -> Cause? {
        let combined = message + "\n" + log
        let has = { (markers: [String]) in markers.contains { combined.contains($0) } }
        if isOutOfMemory(message: message, log: log) {
            return .outOfMemory
        }
        if has(diskFullMarkers) {
            return .diskFull
        }
        if has(offlineMarkers) {
            return .offlineMode
        }
        if combined.contains("GatedRepoError") {
            return .gatedRepo
        }
        if has(repoNotFoundMarkers) {
            return .repoNotFound
        }
        if isGatedRepo(message: message, log: log) {
            return .gatedRepo
        }
        if has(damagedWeightsMarkers) {
            return .damagedWeights
        }
        if has(networkMarkers) {
            return .network
        }
        if let exception = exceptionLine(log), exception.localizedCaseInsensitiveContains("lora") {
            return .lora
        }
        return nil
    }

    /// What went wrong and what to do, in plain sentences, for the failed-job
    /// view's headline; nil when the cause isn't one ``cause(message:log:)`` knows.
    static func explanation(message: String, log: String) -> String? {
        cause(message: message, log: log).map(explanation)
    }

    static func explanation(_ cause: Cause) -> String {
        switch cause {
        case .outOfMemory:
            outOfMemoryLine
        case .diskFull:
            String(
                localized: "The disk is full. Free some space, then retry.",
                comment: "Failed run: the cause and the next step"
            )
        case .offlineMode:
            String(
                localized: """
                The model isn't downloaded, and Offline mode is on. Download it in the Models window, \
                or turn off Offline mode in Settings ▸ Advanced, then retry.
                """,
                comment: "Failed run: the cause and the next step"
            )
        case .network:
            String(
                localized: "The model's files couldn't be downloaded from Hugging Face. Check the internet connection, then retry.",
                comment: "Failed run: the cause and the next step"
            )
        case .repoNotFound:
            String(
                localized: """
                Hugging Face has no model by that name that you can see. Check the name, or if the model is \
                private, add an access token in Settings ▸ Advanced.
                """,
                comment: "Failed run: the cause and the next step"
            )
        case .gatedRepo:
            String(
                localized: """
                This model is gated on Hugging Face. Accept its terms on the model page and add an access \
                token in Settings ▸ Advanced, then retry.
                """,
                comment: "Failed run: the cause and the next step"
            )
        case .damagedWeights:
            String(
                localized: "The model's files are damaged. Delete them in the Models window and download them again.",
                comment: "Failed run: the cause and the next step"
            )
        case .lora:
            String(
                localized: "A LoRA couldn't be applied. Check that it was made for this model, or turn it off, then retry.",
                comment: "Failed run: the cause and the next step"
            )
        }
    }

    /// The failure notification's body: a short cause and where to look. The
    /// app's own messages are already sentences, so one with no Python exception
    /// behind it is shown as it is.
    static func notificationBody(message: String, log: String) -> String {
        let details = String(localized: "Open the app for details.", comment: "Failure notification: the next step")
        guard let cause = cause(message: message, log: log) else {
            return exceptionLine(log) == nil ? line(message: message, log: log) : details
        }
        let brief = switch cause {
        case .outOfMemory:
            String(localized: "The Mac ran out of memory.", comment: "Failure notification: the cause")
        case .diskFull:
            String(localized: "The disk is full.", comment: "Failure notification: the cause")
        case .offlineMode:
            String(localized: "The model isn't downloaded, and Offline mode is on.", comment: "Failure notification: the cause")
        case .network:
            String(localized: "The model couldn't be downloaded.", comment: "Failure notification: the cause")
        case .repoNotFound:
            String(localized: "The model wasn't found on Hugging Face.", comment: "Failure notification: the cause")
        case .gatedRepo:
            String(localized: "The model needs access on Hugging Face.", comment: "Failure notification: the cause")
        case .damagedWeights:
            String(localized: "The model's files are damaged.", comment: "Failure notification: the cause")
        case .lora:
            String(localized: "A LoRA couldn't be applied.", comment: "Failure notification: the cause")
        }
        return brief + " " + details
    }

    /// Whether the failure was a gated or private Hugging Face repo, which needs
    /// the user to accept its terms and add a token.
    static func isGatedRepo(message: String, log: String) -> Bool {
        let combined = message + "\n" + log
        return gatedMarkers.contains { combined.contains($0) }
    }

    /// The Hugging Face model page of the repo the log says failed, from the
    /// URL huggingface_hub prints (`…/org/name/resolve/main/…` or
    /// `…/api/models/org/name/…`); nil when the log names none.
    static func repoPageURL(message: String, log: String) -> URL? {
        let combined = message + "\n" + log
        guard let match = combined.firstMatch(of: #/https://huggingface\.co/(?:api/models/)?([\w.\-]+)/([\w.\-]+)/#),
              match.output.1 != "api" else { return nil }
        return URL(string: "https://huggingface.co/\(match.output.1)/\(match.output.2)")
    }

    /// Whether the job ran out of this Mac's memory, as a large model on a small Mac
    /// can while it loads.
    static func isOutOfMemory(message: String, log: String) -> Bool {
        let combined = message + "\n" + log
        return outOfMemoryMarkers.contains { combined.contains($0) }
    }

    /// `ValueError: …`, `torch.OutOfMemoryError: …`, `Exception: …`, `KeyboardInterrupt`
    /// — a dotted name ending in (or being) Error, Exception or Interrupt, alone or
    /// followed by a colon.
    private static func isExceptionLine(_ line: String) -> Bool {
        line.range(
            of: #"^(?:[A-Za-z_][\w.]*)?(Error|Exception|Interrupt)(:.*)?$"#,
            options: .regularExpression
        ) != nil
    }
}
