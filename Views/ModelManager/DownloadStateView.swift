import SwiftUI

/// One download row of the Models window: what it is, then its buttons. While it runs, the
/// buttons give way to progress and Cancel on a line of their own, so a long readout never
/// squeezes the row; a failure's message goes there too.
struct DownloadRowView<Title: View, Actions: View>: View {
    let phase: WeightDownloadStore.Phase?
    let cached: Bool
    let meter: DownloadMeter?
    /// The failed run's log, when there is one to show.
    let log: String?
    let cancel: () -> Void
    @ViewBuilder let title: Title
    /// Hidden while the download runs. Usually a ``DownloadStateView``.
    @ViewBuilder let actions: Actions

    private var isRunning: Bool {
        phase == .running
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                title
                Spacer(minLength: 8)
                if !isRunning {
                    actions
                }
            }
            if isRunning, let meter {
                // Set off from the title above and centred in the pane.
                DownloadRunningView(meter: meter, cancel: cancel)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            }
            if case let .failed(message)? = phase {
                DownloadFailureView(message: message, log: log)
            }
        }
        .cachedRowHighlight(cached && !isRunning)
    }
}

/// The buttons of a ``DownloadRowView``: Failed and Retry after an error, else Delete… or a
/// Download button. A cached row says so with ``View/cachedRowHighlight(_:)``, not a label.
struct DownloadStateView: View {
    let phase: WeightDownloadStore.Phase?
    let cached: Bool
    let start: () -> Void
    /// nil leaves a cached row without a Delete… button.
    let remove: (() -> Void)?
    /// False greys out Download, e.g. while HF offline mode would make it do nothing.
    var canStart = true

    var body: some View {
        switch phase {
        case .running:
            EmptyView()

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
