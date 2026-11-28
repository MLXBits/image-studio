import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The `/history` poll's decisions, apart from the network: when a run is done or
/// failed, when to ask `/queue`, and how long failed polls are tolerated. The clock is
/// passed in, so a minute of failures costs nothing here.
@MainActor
struct ComfyPollPolicyTests {
    private typealias Policy = ComfyPollPolicy
    private typealias Record = ComfyUIClient.HistoryRecord

    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private let output = ComfyOutputFile(filename: "out.png", subfolder: "", type: "output")
    private let blip = ComfyUIError.unreachable("connection lost")

    /// The server answers `{}` until the prompt ends: no record yet.
    private var noRecord: Record {
        Record()
    }

    /// A record without `completed`, as a run still being written looks.
    private var runningRecord: Record {
        Record(found: true)
    }

    private func policy(maxWait: TimeInterval = 3600, blipWindow: TimeInterval = 60) -> Policy {
        Policy(timing: ComfyPollTiming(interval: 1, maxWait: maxWait, blipWindow: blipWindow), startedAt: start)
    }

    private func at(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    @Test func aCompletedRecordWithOutputsEndsTheRun() {
        var p = policy()
        #expect(p.answered(Record(found: true, completed: true, outputs: [output])) == .done([output]))
    }

    @Test func aCompletedRecordWithoutOutputsFails() {
        var p = policy()
        #expect(p.answered(Record(found: true, completed: true)) == .fail(.noImageOutput))
    }

    /// `completed == false` fails with the best diagnostic the record has.
    @Test func aFailedRecordFailsWithItsDiagnostic() {
        var p = policy()
        let oom = Record(found: true, statusMessage: "error", errorMessage: "CUDA out of memory", completed: false)
        #expect(p.answered(oom) == .fail(.executionFailed("CUDA out of memory")))
        #expect(p.answered(Record(found: true, statusMessage: "error", completed: false)) == .fail(.executionFailed("error")))
        #expect(p.answered(Record(found: true, statusMessage: "", completed: false))
            == .fail(.executionFailed("the server reported an execution failure with no details")))
    }

    /// Older ComfyUI writes only an error status, without `completed`.
    @Test func anErrorWithoutCompletedFails() {
        var p = policy()
        #expect(p.answered(Record(found: true, errorMessage: "node 9 failed")) == .fail(.executionFailed("node 9 failed")))
    }

    /// Without a record, every tenth poll asks `/queue` whether the prompt is still held.
    @Test func pollsWithoutARecordAskTheQueueEveryTenth() {
        var p = policy()
        for round in 0 ..< 2 {
            for poll in 1 ..< Policy.pollsPerQueueCheck {
                #expect(p.answered(noRecord) == .poll, "round \(round), poll \(poll)")
            }
            #expect(p.answered(noRecord) == .checkQueue, "round \(round)")
        }
    }

    /// A record still running is the server's: it never needs the queue check.
    @Test func aRunningRecordNeverAsksTheQueue() {
        var p = policy()
        for _ in 0 ..< Policy.pollsPerQueueCheck * 2 {
            #expect(p.answered(runningRecord) == .poll)
        }
    }

    /// Quick failures are tolerated up to the limit; the last one fails with its own error.
    @Test func failedPollsStopAtTheLimit() {
        var p = policy()
        for n in 1 ..< Policy.maxConsecutiveFailures {
            #expect(p.failed(blip, sentAt: at(Double(n) / 100), now: at(Double(n) / 100)) == .poll, "failure \(n)")
        }
        #expect(p.failed(.httpStatus(503, "busy"), sentAt: at(1), now: at(1)) == .fail(.httpStatus(503, "busy")))
    }

    /// Any answer resets the failure count and the window.
    @Test func anAnswerResetsTheFailures() {
        var p = policy(blipWindow: 10)
        for n in 1 ..< Policy.maxConsecutiveFailures {
            _ = p.failed(blip, sentAt: at(Double(n) / 100), now: at(Double(n) / 100))
        }
        #expect(p.answered(runningRecord) == .poll)
        #expect(p.failed(blip, sentAt: at(20), now: at(20)) == .poll)
        #expect(p.failed(blip, sentAt: at(25), now: at(25)) == .poll)
    }

    /// Slow failures stop at the window, counted from when the first failed poll was sent.
    @Test func failedPollsStopAtTheWindowFromTheFirstSend() {
        var p = policy(blipWindow: 60)
        #expect(p.failed(blip, sentAt: at(0), now: at(30)) == .poll)
        #expect(p.failed(blip, sentAt: at(31), now: at(59)) == .poll)
        #expect(p.failed(blip, sentAt: at(60), now: at(61)) == .fail(blip))
    }

    /// The window is closed at exactly its length.
    @Test func theWindowEndsAtExactlyItsLength() {
        var p = policy(blipWindow: 60)
        #expect(p.failed(blip, sentAt: at(0), now: at(60)) == .fail(blip))
    }

    /// A fork or ComfyUI-compatible server may write only an error status, with neither
    /// `completed` nor a diagnostic. The run fails at once instead of polling until the deadline.
    @Test func aStatusOnlyErrorFails() {
        let noDetails = ComfyUIError.executionFailed("the server reported an execution failure with no details")
        for answer in [#"{"p1":{"status":{"status_str":"error"}}}"#, #"{"p1":{"status":"error"}}"#] {
            let json = try? JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any]
            var p = policy()
            #expect(p.answered(Record(json ?? [:], promptID: "p1")) == .fail(noDetails), "\(answer)")
        }
    }

    /// The same servers may write a success status without `completed`: it ends the run
    /// like `completed == true` does, instead of polling until the deadline.
    @Test func aStatusOnlySuccessEndsTheRun() {
        var p = policy()
        #expect(p.answered(Record(found: true, statusMessage: "success", outputs: [output])) == .done([output]))
        #expect(p.answered(Record(found: true, statusMessage: "success")) == .fail(.noImageOutput))
    }

    /// Any other status is still a running record.
    @Test func anUnknownStatusKeepsPolling() {
        var p = policy()
        #expect(p.answered(Record(found: true, statusMessage: "running")) == .poll)
    }

    @Test func theRunTimesOutAtMaxWait() {
        let p = policy(maxWait: 100)
        #expect(!p.isPastDeadline(at: at(99)))
        #expect(p.isPastDeadline(at: at(100)))
    }
}
