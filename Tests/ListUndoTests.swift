import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Taking entries out of a settings list and putting them back where they were.
struct ListUndoTests {
    private struct Row: Identifiable, Equatable {
        let id: Int
    }

    private let rows = (0 ..< 5).map(Row.init)

    @Test func removedKeepsEachEntrysIndex() {
        let removed = ListUndo.removed(from: rows) { $0.id.isMultiple(of: 2) }
        #expect(removed.map(\.index) == [0, 2, 4])
        #expect(removed.map(\.element.id) == [0, 2, 4])
    }

    @Test func reinsertingRestoresTheOriginalOrder() {
        let removed = ListUndo.removed(from: rows) { $0.id.isMultiple(of: 2) }
        let left = rows.filter { !$0.id.isMultiple(of: 2) }

        #expect(ListUndo.reinserting(removed, into: left) == rows)
    }

    @Test func anIndexPastTheEndGoesLast() {
        let removed = ListUndo.removed(from: rows) { $0.id == 4 }
        #expect(ListUndo.reinserting(removed, into: [Row(id: 0)]) == [Row(id: 0), Row(id: 4)])
    }

    @Test func anEntryAlreadyBackIsNotAddedTwice() {
        let removed = ListUndo.removed(from: rows) { $0.id == 1 }
        #expect(ListUndo.reinserting(removed, into: rows) == rows)
    }
}
