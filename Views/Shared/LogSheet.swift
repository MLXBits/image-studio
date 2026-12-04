import AppKit
import SwiftUI

/// A log in a sheet: a job's or an image's mflux log, or Gemma's. It opens at a
/// reasonable size and can be made larger to read long lines (HIG-W4-07). A
/// read-only surface, so its one button is Close, on Esc and ⌘. (HIG-W4-08).
struct LogSheet: View {
    let title: LocalizedStringKey
    let text: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LogTextView(text: text, fontSize: NSFont.smallSystemFontSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
        .resizableSheet(min: CGSize(width: 480, height: 320), ideal: CGSize(width: 640, height: 480))
    }
}
