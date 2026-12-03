import AppKit
import SwiftUI

extension View {
    /// Shows `alert` while it is set; dismissing it sets it to nil. OK is the
    /// default button. An alert about a file also offers Show in Finder, so the
    /// message needn't spell out its path (HIG-W4-13).
    func errorAlert(_ alert: Binding<AppAlert?>) -> some View {
        self.alert(
            Text(verbatim: alert.wrappedValue?.title ?? ""),
            isPresented: Binding(
                get: { alert.wrappedValue != nil },
                set: {
                    if !$0 {
                        alert.wrappedValue = nil
                    }
                }
            ),
            presenting: alert.wrappedValue
        ) { shown in
            if shown.files.isEmpty {
                Button("OK", role: .cancel) {}
            } else {
                // OK first, with no role: the first plain button is the alert's
                // default, so Return dismisses rather than opening Finder.
                Button("OK") {}
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(shown.files)
                }
            }
        } message: { shown in
            Text(verbatim: shown.message)
        }
    }
}
