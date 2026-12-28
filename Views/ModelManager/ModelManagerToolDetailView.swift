import SwiftUI

/// The Models window's pane for SeedVR2, the upscaler: one download per size.
struct SeedVR2DetailView: View {
    struct Size {
        let label: String
        let name: String
        let is7B: Bool
    }

    static let sizes = [
        Size(label: "3B", name: "seedvr2-3b", is7B: false), Size(label: "7B", name: "seedvr2-7b", is7B: true),
    ]

    @Environment(AppSettings.self) private var settings
    @Environment(WeightDownloadStore.self) private var weightDownloads
    /// mflux's download specs by name, from the window's probe; nil until it answers or if it fails.
    let specs: [String: HFDownloadSpec]?
    /// True while the probe is still asking mflux, as opposed to having failed.
    let loading: Bool
    /// The size whose Delete asks for confirmation now.
    @State private var removing: Size?

    var body: some View {
        // Reading the revision re-evaluates the cached flags when a download or removal finishes.
        let _ = weightDownloads.revision // swiftlint:disable:this redundant_discardable_let
        // Read here, not in the rows: the ForEach's closure runs only if SwiftUI
        // sees its captures change, and a removal changes only the disk.
        let onDisk = Set(Self.sizes.map(\.name).filter { cached($0) })
        ToolDetailLayout(
            title: "SeedVR2",
            blurb: "Upscales an existing image. 3B is fast; 7B is sharper and slower."
                + " Both are quantized in memory, so there's one download per size."
        ) {
            ForEach(Self.sizes, id: \.name) { size in
                sizeRow(size, cached: onDisk.contains(size.name))
            }
            if isDownloading {
                BackgroundDownloadCaption()
            }
        }
        .confirmationDialog(
            "Delete the SeedVR2 \(removing?.label ?? "") weights?",
            isPresented: Binding { removing != nil } set: { isShown in
                if !isShown {
                    removing = nil
                }
            },
            titleVisibility: .visible,
            presenting: removing
        ) { size in
            Button("Delete", role: .destructive) { remove(size) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They're deleted from disk, not moved to the Trash. You can download them again later.")
        }
    }

    private var isDownloading: Bool {
        Self.sizes.contains { weightDownloads.runs[.seedVR2(is7B: $0.is7B)]?.phase == .running }
    }

    private func cached(_ name: String) -> Bool {
        specs?[name].map { ModelInventory.isCached($0, hubDir: settings.hfHubDir) } ?? false
    }

    /// Deletes `size`'s files, keeping the VAE while the other size is on
    /// disk; the last size takes the whole repo with it.
    private func remove(_ size: Size) {
        guard !isDownloading, let spec = specs?[size.name] else { return }
        let other = Self.sizes.first { $0.name != size.name && cached($0.name) }
        let kept = other.flatMap { specs?[$0.name] }
        Task {
            if let files = WeightDownloadStore.filesToRemove(spec, keeping: kept) {
                await weightDownloads.deleteFiles(files, repo: spec.repo, settings: settings)
            } else {
                await weightDownloads.deleteRepo(spec.repo, settings: settings)
            }
        }
    }

    private func sizeRow(_ size: Size, cached: Bool) -> some View {
        let target = DownloadTarget.seedVR2(is7B: size.is7B)
        let run = weightDownloads.runs[target]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(size.label).fontWeight(.medium).frame(width: 56, alignment: .leading)
                Spacer(minLength: 8)
                if let spec = specs?[size.name] {
                    DownloadStateView(
                        phase: run?.phase, cached: cached,
                        start: { weightDownloads.start(target, spec: spec, totalBytes: nil, settings: settings) },
                        cancel: { weightDownloads.cancel(target) },
                        // Hidden while either size downloads: they share the VAE.
                        remove: isDownloading ? nil : { removing = size },
                        meter: run.map { WeightDownloadStore.meter(for: $0) },
                        // One size at a time: both land in one folder, so each
                        // bar would count the other's bytes.
                        canStart: !isDownloading
                    )
                } else if loading {
                    ProgressView().controlSize(.small)
                    Text("Checking mflux…").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Downloads on first upscale").font(.caption).foregroundStyle(.secondary)
                }
            }
            if case let .failed(message)? = run?.phase, let run {
                DownloadFailureView(message: message, log: run.log)
            }
        }
        .cachedRowHighlight(cached && run?.phase != .running)
    }
}

/// The Models window's pane for Gemma, the local language model behind captions and scenarios.
struct GemmaDetailView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(WeightDownloadStore.self) private var weightDownloads
    @Environment(ModelDownloadStore.self) private var modelDownloads
    @State private var confirmingRemove = false
    /// The last failed fetch and the repo it was for, so a failure never shows against another Gemma setting.
    @State private var downloadError: (repo: String, message: String)?

    private var repo: String {
        settings.gemmaModel
    }

    private var phase: WeightDownloadStore.Phase? {
        if modelDownloads.active[repo] != nil {
            return .running
        }
        guard let downloadError, downloadError.repo == repo else { return nil }
        return .failed(downloadError.message)
    }

    var body: some View {
        // Reading the revision re-evaluates the cached flag when a removal finishes.
        let _ = weightDownloads.revision // swiftlint:disable:this redundant_discardable_let
        ToolDetailLayout(
            title: "Gemma",
            blurb: "The local language model behind the Scenario Generator and Ideogram captions."
        ) {
            Text(repo).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if FileAccessPath.isLocal(repo) {
                Text("Local model — managed outside the app").foregroundStyle(.secondary)
            } else {
                row
                if phase == .running {
                    BackgroundDownloadCaption()
                }
            }
        }
        .confirmationDialog("Delete the Gemma weights?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let repo = repo
                guard modelDownloads.active[repo] == nil else { return }
                Task {
                    await weightDownloads.deleteRepo(repo, settings: settings)
                    modelDownloads.forget(repo)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They're deleted from disk, not moved to the Trash. They download again the next time they're needed.")
        }
    }

    private var row: some View {
        let hubDir = settings.hfHubDir
        let cached = ModelDownloadStore.hasCachedWeights(repo: repo, hubDir: hubDir)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                if cached {
                    Text(ModelDownloadStore.bytesOnDisk(repo: repo, hubDir: hubDir).formatted(.byteCount(style: .file)))
                        .foregroundStyle(.secondary)
                } else if phase == nil, let size = modelDownloads.sizes[repo] {
                    // Its size before the first use fetches it (HIG-W9-14).
                    Text("\(size.formatted(.byteCount(style: .file))) download").foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                DownloadStateView(
                    phase: phase, cached: cached, start: start,
                    cancel: { modelDownloads.cancel(repo) },
                    remove: { confirmingRemove = true },
                    meter: modelDownloads.meter(for: repo), canStart: !settings.hfOffline
                )
            }
            if settings.hfOffline, !cached, phase == nil {
                Text("Offline mode is on (\(SettingsPath.text(.downloads)))").font(.caption).foregroundStyle(.secondary)
            }
            if case let .failed(message)? = phase {
                DownloadFailureView(message: message, log: nil)
            }
        }
        .cachedRowHighlight(cached && phase != .running)
        .task(id: repo) {
            if !cached {
                await modelDownloads.lookUpSize(of: repo, settings: settings)
            }
        }
    }

    private func start() {
        downloadError = nil
        let repo = repo
        Task {
            do {
                try await modelDownloads.ensureAvailable(repo, settings: settings)
            } catch is CancellationError {
                // The person pressed Cancel: not a failure.
            } catch {
                downloadError = (repo, error.localizedDescription)
            }
        }
    }
}

/// Title, blurb and a body of rows: the frame the tool panes and the Custom pane share.
struct ToolDetailLayout<Content: View>: View {
    let title: String
    let blurb: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.title2.bold())
                Text(blurb)
                Divider()
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }
}
