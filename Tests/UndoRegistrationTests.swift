import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Paired undo and redo through a real UndoManager, one group per step as a user
/// event would make.
@MainActor
struct UndoRegistrationTests {
    private final class Box {
        var value = "old"
    }

    private func manager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    private func register(_ box: Box, on manager: UndoManager, to new: String) {
        let old = box.value
        manager.beginUndoGrouping()
        box.value = new
        UndoRegistration.register(manager, name: "Change", undo: { box.value = old }, redo: { box.value = new })
        manager.endUndoGrouping()
    }

    @Test func undoAndRedoGoBackAndForthMoreThanOnce() {
        let manager = manager()
        let box = Box()
        register(box, on: manager, to: "new")

        for _ in 0 ..< 2 {
            manager.undo()
            #expect(box.value == "old")
            #expect(manager.canRedo)
            manager.redo()
            #expect(box.value == "new")
            #expect(manager.canUndo)
        }
    }

    @Test func theActionNameShowsForUndoAndRedo() {
        let manager = manager()
        let box = Box()
        register(box, on: manager, to: "new")

        #expect(manager.undoActionName == "Change")
        manager.undo()
        #expect(manager.redoActionName == "Change")
    }

    @Test func stepsUndoInReverseOrder() {
        let manager = manager()
        let box = Box()
        register(box, on: manager, to: "a")
        register(box, on: manager, to: "b")

        manager.undo()
        #expect(box.value == "a")
        manager.undo()
        #expect(box.value == "old")
        manager.redo()
        manager.redo()
        #expect(box.value == "b")
    }

    @Test func withoutAnUndoManagerNothingIsRegistered() {
        var ran = false
        UndoRegistration.register(nil, name: "Change", undo: { ran = true }, redo: {})
        #expect(!ran)
    }
}
