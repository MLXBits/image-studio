import Foundation

/// How ``ComfyUIClient/generate`` paces its `/history` poll and when it gives up.
struct ComfyPollTiming {
    /// 1 Hz polls, an hour per run, and a minute of failed polls in a row.
    static let standard = Self(interval: 1, maxWait: 3600, blipWindow: 60)

    /// Seconds between polls.
    let interval: TimeInterval
    /// Seconds a run may take before it fails as timed out.
    let maxWait: TimeInterval
    /// Seconds failed polls in a row are tolerated, counted from when the first was sent.
    let blipWindow: TimeInterval

    var intervalNanoseconds: UInt64 {
        UInt64(interval * 1_000_000_000)
    }
}

/// What the `/history` poll does after each answer or failed fetch. It holds the poll's
/// counters and takes the clock as an argument, so every decision is tested without a
/// server; ``ComfyUIClient/generate`` only fetches, sleeps and acts on ``Next``.
///
/// A transient LAN blip drops a fetch without failing the server-side run, so one bad
/// poll must not kill an hour-long job. Failed polls in a row are tolerated (any answer
/// resets them) until there are ``maxConsecutiveFailures`` of them or
/// ``ComfyPollTiming/blipWindow`` has passed since the first was sent.
struct ComfyPollPolicy {
    enum Next: Equatable {
        /// The prompt finished with these outputs.
        case done([ComfyOutputFile])
        /// The run failed with this error.
        case fail(ComfyUIError)
        /// Ask `/queue` whether the server still holds the prompt, then poll again.
        case checkQueue
        /// Poll again after the interval.
        case poll
    }

    /// Failed polls in a row tolerated: about a minute at the standard 1 Hz poll when
    /// each failure is quick. A poll that waits out its timeout is slow, so the blip
    /// window caps the time too.
    static let maxConsecutiveFailures = 60
    /// Polls without a history record between checks that `/queue` still holds the
    /// prompt: about 10 s at the standard rate.
    static let pollsPerQueueCheck = 10
    /// The diagnostic when a failed record says nothing more than that it failed.
    static let noDetails = "the server reported an execution failure with no details"

    private let deadline: Date
    private let blipWindow: TimeInterval
    private var consecutiveFailures = 0
    /// When the first of the current failed polls was sent: a vanished host fails a
    /// poll only once its request times out.
    private var failingSince: Date?
    private var pollsWithoutRecord = 0

    init(timing: ComfyPollTiming, startedAt: Date) {
        deadline = startedAt.addingTimeInterval(timing.maxWait)
        blipWindow = timing.blipWindow
    }

    func isPastDeadline(at now: Date) -> Bool {
        now >= deadline
    }

    /// The server answered `/history` with `record`.
    mutating func answered(_ record: ComfyUIClient.HistoryRecord) -> Next {
        consecutiveFailures = 0
        failingSince = nil
        switch record.completed {
        case true?:
            return record.outputs.isEmpty ? .fail(.noImageOutput) : .done(record.outputs)
        // A failed prompt surfaces three ways, and all must fail the job; a poll that
        // looks only for success sits at "Generating…" until the deadline:
        //   1. `completed == false` with an execution_error in status.messages (CUDA OOM);
        //   2. no `completed` key but an error message;
        //   3. no `completed` key and no message, only an error status. Upstream ComfyUI
        //      always writes `completed` beside `status_str`; this guards forks and other
        //      ComfyUI-compatible servers that write {"status": "error"} or
        //      {"status": {"status_str": "error"}}.
        case false?:
            let detail = (record.errorMessage ?? record.statusMessage).flatMap { $0.isEmpty ? nil : $0 }
            return .fail(.executionFailed(detail ?? Self.noDetails))
        case nil:
            if let message = record.errorMessage {
                return .fail(.executionFailed(message))
            }
            // The same servers may end a run with only its status, success or error.
            switch record.statusMessage?.lowercased() {
            case "error":
                return .fail(.executionFailed(Self.noDetails))
            case "success":
                return record.outputs.isEmpty ? .fail(.noImageOutput) : .done(record.outputs)
            default:
                break
            }
            // Queued, running and lost all answer {}: only `/queue` tells them apart.
            guard !record.found else { return .poll }
            pollsWithoutRecord += 1
            guard pollsWithoutRecord >= Self.pollsPerQueueCheck else { return .poll }
            pollsWithoutRecord = 0
            return .checkQueue
        }
    }

    /// A `/history` fetch sent at `sentAt` failed with `error` at `now`: a dropped
    /// connection or a non-2xx answer.
    mutating func failed(_ error: ComfyUIError, sentAt: Date, now: Date) -> Next {
        consecutiveFailures += 1
        let since = failingSince ?? sentAt
        failingSince = since
        guard consecutiveFailures < Self.maxConsecutiveFailures,
              now.timeIntervalSince(since) < blipWindow else { return .fail(error) }
        return .poll
    }
}
