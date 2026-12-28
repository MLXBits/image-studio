import Foundation

/// Reads a failed job's message and log for the failed-job view and the
/// failure notification: the cause in plain sentences when it is a known one,
/// the raw one-line summary, and whether it was a gated Hugging Face repo.
nonisolated enum FailureSummary {
    /// What made a run fail, when it is a cause people can act on (HIG-W5-09).
    enum Cause: Equatable {
        case outOfMemory
        case diskFull
        /// Files the run needed aren't in the cache and weren't fetched: Offline
        /// mode, or a file mflux looks up in the cache only (a tokenizer, a LoRA).
        case filesNotDownloaded
        case network
        /// The repo doesn't exist, or is private to someone else.
        case repoNotFound
        case gatedRepo
        case damagedWeights
        case lora
        /// A ComfyUI run whose server didn't answer.
        case serverUnreachable
    }

    /// The first line of a run on a ComfyUI server's log. Its failures are the
    /// server's, so they get server wording, never advice about this Mac.
    static let comfyRunMarker = "▸ Running on the ComfyUI server at "
    /// The log line a ComfyUI run writes when the server didn't answer: a fixed
    /// line, so the cause is read in any language the error is shown in.
    static let comfyUnreachableMarker = "▸ The ComfyUI server didn't answer."

    private static let diskFullMarkers = ["No space left on device", "[Errno 28]", "ENOSPC"]
    /// huggingface_hub's cache miss with no download allowed: `HF_HUB_OFFLINE=1`, or
    /// `local_files_only=True`, which mflux passes for tokenizers and LoRAs. Both raise
    /// `OfflineModeIsEnabled` or say "outgoing traffic has been disabled".
    private static let notDownloadedMarkers = ["OfflineModeIsEnabled", "outgoing traffic has been disabled"]
    /// requests' and httpx's connection errors (huggingface_hub 1.x uses httpx:
    /// `ConnectError`), and hf_hub_download's own "check your connection".
    private static let networkMarkers = [
        "ConnectionError", "ConnectError", "MaxRetryError", "NameResolutionError", "Failed to resolve",
        "Temporary failure in name resolution", "nodename nor servname provided",
        "Network is unreachable", "No route to host", "ConnectTimeout", "ReadTimeout",
        "Connection reset by peer", "LocalEntryNotFoundError", "check your connection",
        "check your internet connection",
    ]
    private static let repoNotFoundMarkers = ["RepositoryNotFoundError", "Repository Not Found"]
    /// The safetensors library's errors, and MLX's own loader's (`mx.load`), which
    /// mflux uses: `[load_safetensors] Invalid json header length`. Not its `Failed to
    /// open`: a missing or unreadable file isn't a damaged one.
    private static let damagedWeightsMarkers = [
        "SafetensorError", "Error while deserializing header", "HeaderTooLarge", "MetadataIncompleteBuffer",
        "[load_safetensors] Invalid json",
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
    /// exception line in the log or the message (`ValueError: …`), which names the
    /// real cause; otherwise the first line of the message; otherwise the last
    /// non-empty log line.
    static func line(message: String, log: String) -> String {
        if isOutOfMemory(message: message, log: log) {
            return outOfMemoryLine
        }
        if let exception = exceptionLine(message: message, log: log) {
            return exception
        }
        let firstMessageLine = message.split(whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if !firstMessageLine.isEmpty {
            return firstMessageLine
        }
        return logLines(log).last ?? "Unknown error"
    }

    /// The message and the log's diagnostics: the log without the command line,
    /// which carries the prompt and file names, so a prompt that reads "No space
    /// left on device" isn't taken for a full disk. The runner writes the command
    /// on one line (``RunnerSupport/commandLine(tool:args:)``).
    private static func diagnostics(message: String, log: String) -> String {
        ([message] + logLines(log).filter { !$0.hasPrefix("$ ") }).joined(separator: "\n")
    }

    private static func logLines(_ log: String) -> [String] {
        log.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The last Python exception line in the log, which names the real cause, or
    /// else in the message: the warm driver reports `pkg.SomeError: text` there.
    private static func exceptionLine(message: String, log: String) -> String? {
        logLines(log).last { isExceptionLine($0) } ?? logLines(message).last { isExceptionLine($0) }
    }

    /// The cause, when the message or log shows one this knows; nil otherwise.
    /// The order matters: a gated repo's 401 also reads as a missing repo, and a
    /// cache miss with downloads off is not the network. A ComfyUI run knows only
    /// an unreachable server: the rest happened on the server, not this Mac.
    static func cause(message: String, log: String) -> Cause? {
        let combined = diagnostics(message: message, log: log)
        let has = { (markers: [String]) in markers.contains { combined.contains($0) } }
        let lines = logLines(log)
        if lines.contains(where: { $0.hasPrefix(comfyRunMarker) }) {
            return lines.contains(comfyUnreachableMarker) ? .serverUnreachable : nil
        }
        if isOutOfMemory(message: message, log: log) {
            return .outOfMemory
        }
        if has(diskFullMarkers) {
            return .diskFull
        }
        if has(notDownloadedMarkers) {
            return .filesNotDownloaded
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
        if let exception = exceptionLine(message: message, log: log), exception.localizedCaseInsensitiveContains("lora") {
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
        case .filesNotDownloaded:
            String(
                localized: """
                Some files this run needs aren't downloaded. Download the model in the Models window; \
                if Offline mode is on in \(SettingsPath.text(.downloads)), turn it off so runs can fetch them. Then retry.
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
                private, add an access token in \(SettingsPath.text(.downloads)).
                """,
                comment: "Failed run: the cause and the next step"
            )
        case .gatedRepo:
            String(
                localized: """
                This model is gated on Hugging Face. Accept its terms on the model page and add an access \
                token in \(SettingsPath.text(.downloads)), then retry.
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
        case .serverUnreachable:
            String(
                localized: """
                The ComfyUI server didn't answer. Check that it's running and that its address in \
                \(SettingsPath.text(.models)) is right, then retry.
                """,
                comment: "Failed run: the cause and the next step"
            )
        }
    }

    /// The failure notification's body: a short cause and where to look, never
    /// raw output (HIG-W5-09). A cause this doesn't know says only where to look:
    /// the message may be a Python exception's text with its class name missing.
    static func notificationBody(message: String, log: String) -> String {
        let details = String(localized: "Open the app for details.", comment: "Failure notification: the next step")
        guard let cause = cause(message: message, log: log) else {
            return String(localized: "The run stopped with an error.", comment: "Failure notification: the cause")
                + " " + details
        }
        let brief = switch cause {
        case .outOfMemory:
            String(localized: "The Mac ran out of memory.", comment: "Failure notification: the cause")
        case .diskFull:
            String(localized: "The disk is full.", comment: "Failure notification: the cause")
        case .filesNotDownloaded:
            String(localized: "Some of the model's files aren't downloaded.", comment: "Failure notification: the cause")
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
        case .serverUnreachable:
            String(localized: "The ComfyUI server didn't answer.", comment: "Failure notification: the cause")
        }
        return brief + " " + details
    }

    /// Whether the failure was a gated or private Hugging Face repo, which needs
    /// the user to accept its terms and add a token.
    static func isGatedRepo(message: String, log: String) -> Bool {
        let combined = diagnostics(message: message, log: log)
        return gatedMarkers.contains { combined.contains($0) }
    }

    /// The Hugging Face model page of the repo the log says failed, from the
    /// URL huggingface_hub prints (`…/org/name/resolve/main/…` or
    /// `…/api/models/org/name/…`); nil when the log names none.
    static func repoPageURL(message: String, log: String) -> URL? {
        let combined = diagnostics(message: message, log: log)
        guard let match = combined.firstMatch(of: #/https://huggingface\.co/(?:api/models/)?([\w.\-]+)/([\w.\-]+)/#),
              match.output.1 != "api" else { return nil }
        return URL(string: "https://huggingface.co/\(match.output.1)/\(match.output.2)")
    }

    /// Whether the job ran out of this Mac's memory, as a large model on a small Mac
    /// can while it loads.
    static func isOutOfMemory(message: String, log: String) -> Bool {
        let combined = diagnostics(message: message, log: log)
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
