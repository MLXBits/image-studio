import SwiftUI

/// The trailing half of a Models window download row: progress and Cancel while running,
/// Failed and Retry after an error, else Delete… or a Download button. A cached row says so
/// with ``View/cachedRowHighlight(_:)``, not a label.
struct DownloadStateView: View {
    let phase: WeightDownloadStore.Phase?
    let cached: Bool
    let start: () -> Void
    let cancel: () -> Void
    /// nil leaves a cached row without a Delete… button.
    let remove: (() -> Void)?
    /// What a running download shows; nil for a row that shows it elsewhere.
    let meter: DownloadMeter?
    /// False greys out Download, e.g. while HF offline mode would make it do nothing.
    var canStart = true

    var body: some View {
        switch phase {
        case .running:
            if let meter {
                DownloadRunningView(meter: meter, cancel: cancel)
            }

        case .failed:
            StatusLabel("Failed", role: .error)
                .fixedSize()
            Button("Retry", action: start)
                .modelManagerButton()
                .disabled(!canStart)

        case nil, .done:
            if cached {
                if let remove {
                    // Asks first, so it ends in an ellipsis; "Delete" as in the dialog (HIG-W4-17).
                    Button("Delete…", role: .destructive, action: remove)
                        .modelManagerButton()
                }
            } else {
                Button("Download", action: start)
                    .modelManagerButton()
                    .disabled(!canStart)
            }
        }
    }
}

extension View {
    /// A Models window row button: bordered, regular size, and never squeezed into "Do…"
    /// by a narrow pane (the pane's minimum width leaves room for it instead).
    func modelManagerButton() -> some View {
        buttonStyle(.bordered).controlSize(.regular).fixedSize()
    }
}

/// A running download's bar, progress text and Cancel.
struct DownloadRunningView: View {
    let meter: DownloadMeter
    let cancel: () -> Void

    var body: some View {
        DownloadProgressView(meter: meter) {
            DownloadCancelButton(meter: meter, cancel: cancel)
                .modelManagerButton()
        }
    }
}

extension View {
    /// The faint neutral fill on a Models window row whose weights are on disk; the
    /// row's Ready glyph says why (HIG-W8-05).
    func cachedRowHighlight(_ cached: Bool) -> some View {
        padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                cached ? AnyShapeStyle(.fill.quaternary) : AnyShapeStyle(.clear),
                in: RoundedRectangle(cornerRadius: Radius.container)
            )
    }
}

/// Shown once per pane while a download runs.
struct BackgroundDownloadCaption: View {
    var body: some View {
        Text("You can close this window \u{2014} the download continues.")
            .font(.caption2).foregroundStyle(.secondary)
    }
}

/// A failed download's message, with a button for its log when there is one.
/// The log opens in a sheet, not a scroll box inside the detail's own scroll
/// view (HIG-W4-24).
struct DownloadFailureView: View {
    let message: String
    let log: String?
    @State private var showingLog = false

    var body: some View {
        StatusLabel(verbatim: message, role: .error)
        if let log {
            Button("Show Log…") { showingLog = true }
                .font(.caption)
                .sheet(isPresented: $showingLog) { LogSheet(title: "Download Log", text: log.isEmpty ? "No output." : log) }
        }
    }
}
