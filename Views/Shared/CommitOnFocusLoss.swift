import SwiftUI

/// The commit of the field that has focus, so a caller can run it synchronously
/// (`flush()`) before it reads the form: SwiftUI delivers the focus change later.
@MainActor
enum PendingFieldCommit {
    private static var pending: (token: UUID, commit: () -> Void)?

    static func register(_ token: UUID, _ commit: @escaping () -> Void) {
        pending = (token, commit)
    }

    /// Removes the registration only if `token` still owns it.
    static func clear(_ token: UUID) {
        if pending?.token == token {
            pending = nil
        }
    }

    /// Runs `token`'s commit and clears it, only if `token` still owns the registration.
    static func flush(_ token: UUID) {
        if pending?.token == token {
            flush()
        }
    }

    /// Runs the focused field's commit, if any, and clears it.
    static func flush() {
        guard let current = pending else { return }
        pending = nil
        current.commit()
    }

    /// Ends editing, committing the half-typed field first.
    static func flushAndEndEditing() {
        flush()
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
}

/// Holds a modifier's latest `commit`, refreshed on every body pass, so a
/// registered flush never runs a closure that captured stale inputs.
final class CommitAction {
    var run: () -> Void = {}
    /// Set when a flush committed this field: the late focus-loss that follows must not
    /// commit again, or its draft could overwrite a value written since.
    private(set) var flushed = false

    func flush() {
        run()
        flushed = true
    }

    func focusGained() {
        flushed = false
    }

    /// Commits unless a flush already did.
    func focusLost() {
        if !flushed {
            run()
        }
    }
}

/// Commits when focus leaves; owns its focus state, so the field gets one `.focused`.
private struct CommitsOnOwnFocusLoss: ViewModifier {
    let commit: () -> Void
    @FocusState private var focused: Bool
    @State private var token = UUID()
    @State private var action = CommitAction()

    func body(content: Content) -> some View {
        action.run = commit
        return content
            .focused($focused)
            .onSubmit { action.run() }
            // A field that goes away while focused (a sheet closing, a panel switching)
            // keeps what was typed; SwiftUI sends no focus loss for it.
            .onDisappear { PendingFieldCommit.flush(token) }
            .onChange(of: focused) { _, isFocused in
                if isFocused {
                    action.focusGained()
                    PendingFieldCommit.register(token) { action.flush() }
                } else {
                    action.focusLost()
                    PendingFieldCommit.clear(token)
                }
            }
    }
}

/// The same, for a view that already tracks focus: uses its binding and adds no second `.focused`.
private struct CommitsOnExternalFocusLoss: ViewModifier {
    let focus: FocusState<Bool>.Binding
    let commit: () -> Void
    @State private var token = UUID()
    @State private var action = CommitAction()

    func body(content: Content) -> some View {
        action.run = commit
        return content
            .focused(focus)
            .onSubmit { action.run() }
            // A field that goes away while focused (a sheet closing, a panel switching)
            // keeps what was typed; SwiftUI sends no focus loss for it.
            .onDisappear { PendingFieldCommit.flush(token) }
            .onChange(of: focus.wrappedValue) { _, isFocused in
                if isFocused {
                    action.focusGained()
                    PendingFieldCommit.register(token) { action.flush() }
                } else {
                    action.focusLost()
                    PendingFieldCommit.clear(token)
                }
            }
    }
}

extension View {
    /// Runs `commit` when the field is submitted and when it loses focus, so a value
    /// is checked once the user is done typing rather than on every keystroke.
    /// Apply it directly to the `TextField`. Pass `focus` when the view reads its own
    /// focus state; the modifier then applies `.focused` with it, and the field must
    /// not add another. `commit` should be idempotent: Return followed by a focus loss
    /// runs it twice.
    @ViewBuilder
    func commitsOnFocusLoss(focus: FocusState<Bool>.Binding? = nil, _ commit: @escaping () -> Void) -> some View {
        if let focus {
            modifier(CommitsOnExternalFocusLoss(focus: focus, commit: commit))
        } else {
            modifier(CommitsOnOwnFocusLoss(commit: commit))
        }
    }
}
