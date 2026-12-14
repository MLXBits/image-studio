import SwiftUI

private struct CommitsOnFocusLoss: ViewModifier {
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

extension View {
    /// Runs `commit` when the field is submitted and when it loses focus, so a value
    /// is checked once the user is done typing rather than on every keystroke.
    /// Apply it directly to the `TextField`. `commit` should be idempotent: Return
    /// followed by a focus loss runs it twice.
    func commitsOnFocusLoss(_ commit: @escaping () -> Void) -> some View {
        modifier(CommitsOnFocusLoss(commit: commit))
    }
}
