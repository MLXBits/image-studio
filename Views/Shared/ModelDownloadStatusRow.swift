import SwiftUI

/// While the app downloads `model` (``ModelDownloadStore``): a bar, how much has
/// landed of how much, Cancel, and a note that closing the window doesn't stop
/// it (#18).
struct ModelDownloadStatusRow: View {
    @Environment(ModelDownloadStore.self) private var downloads
    @Environment(AppSettings.self) private var settings
    let model: String

    var body: some View {
        if let meter = downloads.meter(for: model, hubDir: settings.hfHubDir) {
            VStack(alignment: .leading, spacing: 2) {
                // Stacked: the caption editor sits in the 350pt parameters pane.
                DownloadProgressView(meter: meter, stacked: true) {
                    DownloadCancelButton(meter: meter) { downloads.cancel(model) }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Downloading \(model) (first use only). It keeps going if you close this window.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .task(id: model) { await downloads.lookUpSize(of: model, settings: settings) }
        }
    }
}
