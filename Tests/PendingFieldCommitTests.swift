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
}
