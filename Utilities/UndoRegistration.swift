import Foundation

/// Registers a change with Edit ▸ Undo and Redo. `undo` puts the old state back
/// and `redo` puts the new one back; each run registers the other, so the change
/// goes back and forth as often as the user likes.
///
/// Use it for state a closure can set back as it was: flags, form fields, lists in
/// settings. A change that moves files can't, because undoing it can put a file
/// somewhere new; the gallery registers those itself.
enum UndoRegistration {
    /// The target UndoManager files the actions under. One for the app: no caller
    /// removes actions by target, and a shared object outlives every action.
    private final class Target {
        static let shared = Target()
    }

    /// Does nothing without an undo manager (a view outside a window).
    static func register(
        _ undoManager: UndoManager?,
        name: String,
        undo: @escaping () -> Void,
        redo: @escaping () -> Void
    ) {
        guard let undoManager else { return }
        // Weak: the manager owns this action, so a strong capture is a cycle.
        undoManager.registerUndo(withTarget: Target.shared) { [weak undoManager] _ in
            undo()
            // Registered while undoing, this lands on the redo stack (and the reverse).
            register(undoManager, name: name, undo: redo, redo: undo)
        }
        undoManager.setActionName(name)
    }
}
