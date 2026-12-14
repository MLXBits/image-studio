import SwiftUI

/// Commits when focus leaves; owns its focus state, so the field gets one `.focused`.
private struct CommitsOnOwnFocusLoss: ViewModifier {
    let commit: () -> Void
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in
                if !isFocused {
                    commit()
                }
            }
    }
}

/// The same, for a view that already tracks focus: uses its binding and adds no second `.focused`.
private struct CommitsOnExternalFocusLoss: ViewModifier {
    let focus: FocusState<Bool>.Binding
    let commit: () -> Void

    func body(content: Content) -> some View {
        content
            .focused(focus)
            .onSubmit(commit)
            .onChange(of: focus.wrappedValue) { _, isFocused in
                if !isFocused {
                    commit()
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
