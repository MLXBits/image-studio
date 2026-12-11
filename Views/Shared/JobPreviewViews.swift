import SwiftUI

/// Live stepwise preview for a running job of any family. The bar and the
/// status line under it are the run's one progress indicator (HIG-W5-03).
struct JobStepwisePreviewView<Job: GeneratedJob>: View {
    let job: Job
    let onStop: () -> Void
    /// What VoiceOver says for the image area until the first stepwise frame lands.
    var placeholder: LocalizedStringResource = "Generating…"
    /// A Stop is waiting for the current step to end: the next press forces it (HIG-W5-04).
    var isStopping = false
    /// The model's weights coming down before it loads (HIG-W5-02). Read in
    /// this view's body, so its once-a-second change redraws only the preview.
    var weightFetch: () -> DownloadProgress? = { nil }

    @Environment(AppSettings.self) private var settings
    @State private var displayedImage: NSImage?
    @State private var showLog: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            if showLog {
                logView
            } else {
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    if let img = displayedImage {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .accessibilityLabel("Image in progress")
                    } else {
                        generatingPlaceholder
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding()
            }

            VStack(spacing: 8) {
                if !showLog {
                    Group {
                        if job.isDenoising, job.totalSteps > 0 {
                            ProgressView(value: Double(job.currentStep) / Double(job.totalSteps))
                        } else if let fraction = weightFetch()?.fraction {
                            ProgressView(value: fraction)
                        } else {
                            ProgressView()
                        }
                    }
                    .progressViewStyle(.linear)
                    .padding(.horizontal)
                }

                HStack(spacing: 8) {
                    progressLabel
                    Spacer()
                    Button(showLog ? "Hide Log" : "View Log") { showLog.toggle() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    // The queue drawer's Stop: the queue goes on (HIG-W3-11).
                    // Bordered, its role giving the red: Generate is the window's one
                    // prominent button (HIG-W3-10).
                    Button(isStopping ? "Force Stop" : "Stop", role: .destructive) { onStop() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(isStopping
                            ? "Stop immediately without waiting for the current step; a warm model is unloaded"
                            : "Stop the current job; remaining pending jobs continue")
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 16)
        }
        .onAppear { loadStepwiseImage(path: job.latestStepwisePath) }
        .onChange(of: job.latestStepwisePath) { _, path in loadStepwiseImage(path: path) }
    }

    private var logView: some View {
        LogTextView(
            text: job.log.isEmpty ? "No output yet." : job.log,
            fontSize: settings.logFontSize
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Quiet: the bar and status line below say how the run is going.
    private var generatingPlaceholder: some View {
        Image(systemName: "wand.and.stars")
            .font(.largeTitle)
            .foregroundStyle(.quaternary)
            .accessibilityLabel(Text(placeholder))
    }

    @ViewBuilder
    private var progressLabel: some View {
        if isStopping {
            statusText(Text("Stopping…"))
        } else if job.isDenoising {
            VStack(alignment: .leading, spacing: 1) {
                // Mirror tqdm exactly: currentStep is the completed-step count the CLI shows.
                Text("Step \(job.currentStep)/\(job.totalSteps)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let timing = job.stepTiming {
                    Text(timing)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
        } else if let weightFetch = weightFetch() {
            statusText(Text("Downloading weights… \(weightFetch.detail())"))
                .monospacedDigit()
        } else {
            statusText(job.statusLine.isEmpty ? Text("Loading model…") : Text(verbatim: job.statusLine))
        }
    }

    private func statusText(_ text: Text) -> some View {
        text
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func loadStepwiseImage(path: String?) {
        guard let path else {
            displayedImage = nil
            return
        }
        Task.detached(priority: .userInitiated) {
            let img = NSImage(contentsOfFile: path)
            await MainActor.run {
                guard path == job.latestStepwisePath else { return }
                displayedImage = img
            }
        }
    }
}

/// Completed-image preview for a job of any family: the image, its metadata
/// panel, and whichever actions the family supports. (In practice the preview
/// flips to the gallery item on completion; this is the queue-reselect path.)
struct JobCompletedPreviewView<Job: GeneratedJob>: View {
    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery

    let job: Job
    /// The job's settings for replay (nil when it has none), and its
    /// metadata-panel contents.
    let sidecarOf: (Job) -> AnySidecar?
    let infoOf: (Job) -> ImageMetadataInfo
    var onReplay: ((AnySidecar, ReplayMode) -> Void)?
    var sourceImage: SourceImageAction?
    /// Opens the viewer on the image, with what VoiceOver says for it and its file.
    var onShowFullSize: ((NSImage, String, String?) -> Void)?
    var onUpscale: ((String) -> Void)?
    var logTitle: LocalizedStringKey = "Generation Log"

    @State private var image: NSImage?
    /// `sidecarOf(job)`, read once per output: an upscale's comes from its file.
    @State private var sidecar: AnySidecar?
    @State private var showingLog: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black.opacity(0.05)
                if let img = image {
                    Image(nsImage: img).resizable().scaledToFit()
                        .accessibilityLabel(infoOf(job).imageDescription)
                        .dragsOut(path: job.outputPath, removeSettings: settings.removeSettingsWhenSharing)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding()
            .onTapGesture(count: 2) {
                if let image {
                    onShowFullSize?(image, infoOf(job).imageDescription, job.outputPath)
                }
            }
            .contextMenu { contextMenu }

            ImageMetadataPanel(
                info: infoOf(job),
                onApplySettings: replay(.applySettings),
                onRemix: replay(.remix),
                sourceImage: sourceImage,
                onRevealInFinder: withOutput { path in
                    NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                },
                onShowLog: job.log.isEmpty ? nil : { showingLog = true },
                onUpscale: withOutput(onUpscale)
            )
        }
        // Restarts per output, so a slow earlier load can't land over a newer one.
        .task(id: job.outputPath) { await load() }
        .sheet(isPresented: $showingLog) { LogSheet(title: logTitle, text: job.log) }
    }

    /// The image menu, once the job has an output image.
    @ViewBuilder private var contextMenu: some View {
        if let path = job.outputPath {
            let file = ImageFileCommands(path: path, info: infoOf(job), settings: settings, gallery: gallery)
            ImageMenuView(sections: ImageMenuModel.sections(for: menuContext(file)), shareItems: file.shareItems) { action in
                command(for: action, path: path) ?? file.command(for: action)
            }
        }
    }

    private func menuContext(_ file: ImageFileCommands) -> ImageMenuContext {
        var context = file.context(.jobPreview)
        context.canReplay = replay(.applySettings) != nil
        context.sourceTitle = sourceImage?.input.title
        context.hasLog = !job.log.isEmpty
        return context
    }

    /// The job's own commands on its output at `path`.
    private func command(for action: ImageMenuAction, path: String) -> (() -> Void)? {
        switch action {
        case .applySettings: replay(.applySettings)
        case .remix: replay(.remix)
        case .useAsSource: sourceImage.map { source in { source.use(path) } }
        case .upscale: onUpscale.map { upscale in { upscale(path) } }
        case .showLog: job.log.isEmpty ? nil : { showingLog = true }
        default: nil
        }
    }

    /// A `mode` replay of this job's settings, when it has some to replay.
    private func replay(_ mode: ReplayMode) -> (() -> Void)? {
        guard let onReplay, let sidecar else { return nil }
        return { onReplay(sidecar, mode) }
    }

    /// `action` bound to this job's output image, when it has both.
    private func withOutput(_ action: ((String) -> Void)?) -> (() -> Void)? {
        guard let action, let path = job.outputPath else { return nil }
        return { action(path) }
    }

    private func load() async {
        sidecar = sidecarOf(job)
        // The old output's image would otherwise show under the new one's description.
        image = nil
        guard let path = job.outputPath else { return }
        let img = await Task.detached(priority: .userInitiated) { NSImage(contentsOfFile: path) }.value
        guard !Task.isCancelled else { return }
        image = img
    }
}
