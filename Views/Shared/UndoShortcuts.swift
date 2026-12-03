import SwiftUI

extension View {
    /// Sends ⌘Z and ⇧⌘Z to `undoManager`. For a popover that registers its undo
    /// steps on the main window's manager: the popover is a window of its own,
    /// so Edit ▸ Undo would otherwise ask the popover's empty manager.
    func undoShortcuts(_ undoManager: UndoManager?) -> some View {
        background {
            Group {
                Button("Undo") { undoManager?.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                Button("Redo") { undoManager?.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }
}
