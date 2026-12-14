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

/// Commits when focus leaves; owns its focus state, so the field gets one `.focused`.
private struct CommitsOnOwnFocusLoss: ViewModifier {
    let commit: () -> Void
    @FocusState private var focused: Bool
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onSubmit(commit)
            .onDisappear { PendingFieldCommit.clear(token) }
            .onChange(of: focused) { _, isFocused in
                if isFocused {
                    PendingFieldCommit.register(token, commit)
                } else {
                    commit()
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

    func body(content: Content) -> some View {
        content
            .focused(focus)
            .onSubmit(commit)
            .onDisappear { PendingFieldCommit.clear(token) }
            .onChange(of: focus.wrappedValue) { _, isFocused in
                if isFocused {
                    PendingFieldCommit.register(token, commit)
                } else {
                    commit()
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
