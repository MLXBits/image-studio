import SwiftUI

/// The Models window's pane for Kandinsky ImageSR, the other upscaler: both sizes at each
/// precision, every one its own repo.
struct KandinskyDetailView: View {
    private struct Download: Hashable {
        let model: KandinskyModel
        let quantize: Int

        var target: DownloadTarget {
            .kandinsky(model, quantize: quantize)
        }

        var precision: String {
            quantize == 0 ? "BF16" : "Q\(quantize)"
        }
    }

    @Environment(AppSettings.self) private var settings
    @Environment(WeightDownloadStore.self) private var weightDownloads
    /// The download whose Delete asks for confirmation now.
    @State private var removing: Download?

    private var downloads: [Download] {
        KandinskyModel.allCases.flatMap { model in
            KandinskyModel.quantizeLevels.map { Download(model: model, quantize: $0) }
        }
    }

    var body: some View {
        // Reading the revision re-evaluates the cached flags when a download or removal finishes.
        let _ = weightDownloads.revision // swiftlint:disable:this redundant_discardable_let
        // Read here, not in the rows: see SeedVR2DetailView.
        let onDisk = Set(downloads.filter { $0.model.isOnDisk(quantize: $0.quantize, hubDir: settings.hfHubDir) })
        ToolDetailLayout(
            title: Terms.kandinsky,
            blurb: String(
                localized: """
                Upscales an existing image 2× or 4×, or adds detail at the same size. \
                4B is sharper; Flash 2B is faster and smaller.
                """,
                comment: "Models window: what the Kandinsky ImageSR upscaler does"
            )
        ) {
            ForEach(KandinskyModel.allCases, id: \.self) { model in
                Text(model.sizeLabel).font(.headline)
                ForEach(downloads.filter { $0.model == model }, id: \.self) { download in
                    row(download, cached: onDisk.contains(download))
                }
            }
            if downloads.contains(where: { weightDownloads.runs[$0.target]?.phase == .running }) {
                BackgroundDownloadCaption()
            }
        }
        .confirmationDialog(
            "Delete the \(removing?.model.sizeLabel ?? "") \(removing?.precision ?? "") weights?",
            isPresented: Binding { removing != nil } set: { isShown in
                if !isShown {
                    removing = nil
                }
            },
            titleVisibility: .visible,
            presenting: removing
        ) { download in
            Button("Delete", role: .destructive) {
                let repo = download.model.publishedRepoID(quantize: download.quantize)
                Task { await weightDownloads.deleteRepo(repo, settings: settings) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They're deleted from disk, not moved to the Trash. You can download them again later.")
        }
    }

    private func row(_ download: Download, cached: Bool) -> some View {
        let run = weightDownloads.runs[download.target]
        let size = download.model.sizeGB(quantize: download.quantize)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(download.precision).fontWeight(.medium).frame(width: 56, alignment: .leading)
                Text(Int64(size * 1e9).formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                DownloadStateView(
                    phase: run?.phase, cached: cached,
                    start: { start(download) },
                    cancel: { weightDownloads.cancel(download.target) },
                    remove: { removing = download },
                    meter: run.map { WeightDownloadStore.meter(for: $0) }
                )
            }
            if case let .failed(message)? = run?.phase, let run {
                DownloadFailureView(message: message, log: run.log)
            }
        }
        .cachedRowHighlight(cached && run?.phase != .running)
    }

    private func start(_ download: Download) {
        let repo = download.model.publishedRepoID(quantize: download.quantize)
        weightDownloads.start(
            download.target, spec: HFDownloadSpec(repo: repo, revision: nil, include: []),
            totalBytes: KandinskyModel.publishedSizeBytes(repo: repo), settings: settings
        )
    }
}
