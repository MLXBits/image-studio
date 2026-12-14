import Foundation
@testable import MLXBits_Image_Studio
import Testing

@MainActor
struct PendingFieldCommitTests {
    init() {
        PendingFieldCommit.flush()
    }

    @Test func registerThenFlushRunsOnce() {
        var runs = 0
        PendingFieldCommit.register(UUID()) { runs += 1 }
        PendingFieldCommit.flush()
        PendingFieldCommit.flush()
        #expect(runs == 1)
    }

    @Test func staleClearKeepsNewerRegistration() {
        var runs = 0
        let old = UUID()
        PendingFieldCommit.register(old) {}
        PendingFieldCommit.register(UUID()) { runs += 1 }
        PendingFieldCommit.clear(old)
        PendingFieldCommit.flush()
        #expect(runs == 1)
    }

    @Test func clearWithOwnTokenRemoves() {
        var runs = 0
        let token = UUID()
        PendingFieldCommit.register(token) { runs += 1 }
        PendingFieldCommit.clear(token)
        PendingFieldCommit.flush()
        #expect(runs == 0)
    }

    @Test func flushWithNothingDoesNothing() {
        PendingFieldCommit.flush()
        PendingFieldCommit.flush()
    }

    @Test func flushRunsTheLatestAction() {
        var ran: [String] = []
        let action = CommitAction()
        action.run = { ran.append("old") }
        PendingFieldCommit.register(UUID()) { action.run() }
        action.run = { ran.append("new") }
        PendingFieldCommit.flush()
        #expect(ran == ["new"])
    }

    @Test func flushedFieldSkipsItsLateFocusLoss() {
        var runs = 0
        let action = CommitAction()
        action.run = { runs += 1 }
        action.focusGained()
        PendingFieldCommit.register(UUID()) { action.flush() }
        PendingFieldCommit.flush()
        action.focusLost()
        #expect(runs == 1)
        action.focusGained()
        action.focusLost()
        #expect(runs == 2)
    }

    @Test func tokenFlushRunsOnlyItsOwnRegistration() {
        var runs = 0
        let mine = UUID()
        PendingFieldCommit.register(mine) { runs += 1 }
        PendingFieldCommit.flush(UUID())
        #expect(runs == 0)
        PendingFieldCommit.flush(mine)
        PendingFieldCommit.flush(mine)
        #expect(runs == 1)
    }
}
