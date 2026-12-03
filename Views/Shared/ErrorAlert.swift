import AppKit
import SwiftUI

extension View {
    /// Shows `alert` while it is set; dismissing it sets it to nil. OK is the
    /// default button. An alert about a file also offers Show in Finder, so the
    /// message needn't spell out its path (HIG-W4-13).
    func errorAlert(_ alert: Binding<AppAlert?>) -> some View {
        errorAlert(alert.wrappedValue) { _ in alert.wrappedValue = nil }
    }

    /// Shows `alert` while it is set, and calls `dismiss` with the alert on
    /// screen when it goes: that one, not whatever `alert` is by then, since a
    /// showing alert keeps its content when its source changes.
    func errorAlert(_ alert: AppAlert?, dismiss: @escaping (AppAlert) -> Void) -> some View {
        self.alert(
            Text(verbatim: alert?.title ?? ""),
            // Every way out is a button, which dismisses through `dismiss`.
            isPresented: .constant(alert != nil),
            presenting: alert
        ) { shown in
            if shown.files.isEmpty {
                Button("OK", role: .cancel) { dismiss(shown) }
            } else {
                // OK first, with no role: the first plain button is the alert's
                // default, so Return dismisses rather than opening Finder.
                Button("OK") { dismiss(shown) }
                Button("Show in Finder") {
                    dismiss(shown)
                    NSWorkspace.shared.activateFileViewerSelecting(shown.files)
                }
            }
        } message: { shown in
            Text(verbatim: shown.message)
        }
    }
}
