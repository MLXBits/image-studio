import SwiftUI

/// Before a local language model's first use, says that the first run
/// downloads it, and how much that is (HIG-W9-14). Image models show their
/// download size on the model button; this is Gemma's equivalent, beside the
/// buttons that would fetch it.
struct ModelFirstUseNote: View {
    @Environment(ModelDownloadStore.self) private var downloads
    @Environment(AppSettings.self) private var settings
    let model: String

    var body: some View {
        if needsDownload {
            Group {
                if let size = downloads.sizes[model] {
                    Text("The first run downloads \(model) (\(size.formatted(.byteCount(style: .file)))).")
                } else {
                    Text("The first run downloads \(model).")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .truncationMode(.middle)
            .task(id: model) { await downloads.lookUpSize(of: model, settings: settings) }
        }
    }

    /// A local run would fetch the model first: it's a Hub repo, not on disk
    /// yet, and not downloading now (the status row shows that).
    private var needsDownload: Bool {
        settings.llmBackend == .local
            && downloads.active[model] == nil
            && ModelDownloadStore.needsFetch(model, offline: settings.hfOffline)
            && !ModelDownloadStore.hasCachedWeights(repo: model, hubDir: settings.hfHubDir)
    }
}
