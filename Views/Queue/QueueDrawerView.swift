import SwiftUI

// MARK: - FamilyQueueDrawerView

/// The queue drawer for any family, driven by that family's queue.
struct FamilyQueueDrawerView<Spec: JobRunnerSpec>: View
    where Spec.Job: QueueListedJob, Spec.Store: ProfileScopedJobStore & Observable,
    Spec.Store.PersistedJob == Spec.Job {
    @Environment(AppSettings.self) private var settings
    @Environment(GenerationCoordinator.self) private var coordinator
    @Environment(TimingStore.self) private var timing
    @Environment(\.queueFocusRequest) private var focusRequest

    let queue: FamilyQueue<Spec>
    @Binding var selectedJob: Spec.Job?
    /// The queue opens with focus on the job list, so with keyboard navigation on
    /// Space never lands on Stop or the trash button first.
    @FocusState private var listFocused: Bool
    /// The row menu's Duplicate. Nil for SeedVR2, whose upscales cannot be copied.
    private let duplicate: (@MainActor (Spec.Store, Spec.Job) -> Void)?

    private var store: Spec.Store {
        queue.store
    }

    private var runner: JobRunner<Spec> {
        queue.runner
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if store.jobs.isEmpty {
                emptyState
                    // No list to focus: the request lapses, so the first job
                    // to land doesn't take focus from the prompt.
                    .task { focusRequest?.wrappedValue = false }
            } else {
                jobList
                    .focused($listFocused)
                    // Only as the queue opens: a list that appears as the first job
                    // lands, or after a family switch, leaves focus in the prompt.
                    // `.defaultFocus` lost to the first key view (the trash button)
                    // when tested.
                    .task {
                        guard focusRequest?.wrappedValue == true else { return }
                        focusRequest?.wrappedValue = false
                        listFocused = true
                    }
            }
            if queue.hasFailedJobs {
                Divider()
                footer
            }
        }
    }

    /// Retry All Failed acts on every row, so it sits below them, not in a row's menu.
    private var footer: some View {
        HStack {
            Spacer()
            Button("Retry All Failed") {
                queue.retryAllFailed()
                startNext()
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .help(Text("Run every failed job again", comment: "Tooltip: the queue footer's Retry All Failed button"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var header: some View {
        HStack {
            Text("Queue")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            // Stop All sits beside the title while this queue runs.
            if store.isRunning {
                // The system colours a destructive button; red by hand would read as Error.
                Button(runner.isStopping ? "Force Stop All" : "Stop All", role: .destructive) {
                    runner.cancel()
                    store.cancelAllPending()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(runner.isStopping
                    ? "Stop immediately without waiting for the current step, and cancel all pending jobs"
                    : "Stop the current job and cancel all pending jobs")
            }
            Spacer()
            if store.jobs.contains(where: \.status.isTerminal) {
                PurgeFinishedButton { store.purgeTerminal() }
            }
            if store.isRunning {
                Button(runner.isStopping ? "Force Stop" : "Stop", role: .destructive) { runner.cancel() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help(runner.isStopping
                        ? "Stop immediately without waiting for the current step; a warm model is unloaded"
                        : "Stop the current job; remaining pending jobs continue")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var jobList: some View {
        List(selection: Binding(
            get: { selectedJob?.id },
            set: { id in selectedJob = store.jobs.first { $0.id == id } }
        )) {
            ForEach(store.jobs) { job in
                FamilyQueueJobRow(
                    job: job,
                    onRestart: isRestartable(job) ? { restart(job) } : nil,
                    onCancel: isCancellable(job) ? { cancelJob(job) } : nil
                )
                .tag(job.id)
                .queueRowActions(
                    job, in: store, duplicate: duplicate.map { fn in { fn(store, job) } },
                    cancel: isCancellable(job) ? { cancelJob(job) } : nil, start: startNext
                )
            }
            .onMove { store.movePending(fromOffsets: $0, toOffset: $1) }
        }
        .listStyle(.sidebar)
        // The queue column draws the window's background; the sidebar style's own
        // is darker than the panes beside it.
        .scrollContentBackground(.hidden)
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "No Jobs", systemImage: "list.bullet",
            description: Text("Jobs you generate wait here while another runs.")
        )
        // Fills the drawer: ContentUnavailableView sizes to its content, and
        // the drawer would then centre the header with it.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The drawer for a generating family: its rows can be duplicated.
    init(_ queue: FamilyQueue<Spec>, selectedJob: Binding<Spec.Job?>) where Spec.Job: SeedSplittableJob {
        self.queue = queue
        _selectedJob = selectedJob
        duplicate = { store, job in store.duplicate(job) }
    }

    /// The drawer for SeedVR2, whose rows have no Duplicate. A separate label,
    /// not an overload: a family that lost its `SeedSplittableJob` conformance
    /// would otherwise build here and lose Duplicate silently.
    init(_ queue: FamilyQueue<Spec>, selectedJobWithoutDuplicate selectedJob: Binding<Spec.Job?>) {
        self.queue = queue
        _selectedJob = selectedJob
        duplicate = nil
    }

    private func isRestartable(_ job: Spec.Job) -> Bool {
        switch job.status {
        case .failed, .cancelled: true
        default: false
        }
    }

    private func isCancellable(_ job: Spec.Job) -> Bool {
        switch job.status {
        case .pending, .running: true
        default: false
        }
    }

    private func restart(_ job: Spec.Job) {
        store.restart(job)
        startNext()
    }

    private func startNext() {
        runner.runNext(in: store, settings: settings, coordinator: coordinator, timing: timing)
    }

    private func cancelJob(_ job: Spec.Job) {
        if case .running = job.status {
            runner.cancel()
        } else {
            store.cancelJob(job)
        }
    }
}

// MARK: - FamilyQueueJobRow

private struct FamilyQueueJobRow<Job: QueueListedJob>: View {
    let job: Job
    var onRestart: (() -> Void)?
    var onCancel: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            JobStatusIcon(status: job.status)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.queueRowTitle)
                    .font(.caption)
                    .lineLimit(2)
                Text(job.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let onCancel {
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // Compact: queue rows are dense and cancel/restart sit side by side.
                .buttonStyle(.iconButtonCompact)
                .help("Cancel this job")
                .accessibilityLabel("Cancel job")
            }
            if let onRestart {
                Button(action: onRestart) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.iconButtonCompact)
                .help("Re-queue this job")
                .accessibilityLabel("Re-queue job")
            }
        }
        .padding(.vertical, 2)
        .failureHelp(job.status)
    }
}

// MARK: - Header and status pieces

/// Clears finished jobs from a queue drawer, after a confirmation: their logs go with them.
private struct PurgeFinishedButton: View {
    let purge: () -> Void
    @State private var confirming = false

    var body: some View {
        Button {
            confirming = true
        } label: {
            Image(systemName: "trash")
                .font(.caption)
        }
        .buttonStyle(.iconButton)
        .foregroundStyle(.secondary)
        .help("Remove all completed, failed, and cancelled jobs")
        .accessibilityLabel("Remove finished jobs")
        .confirmationDialog("Remove finished jobs?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Remove", role: .destructive, action: purge)
        } message: {
            Text("Completed, failed, and cancelled jobs leave the queue. Saved images stay in the gallery.")
        }
    }
}

/// A queue row's status glyph.
private struct JobStatusIcon: View {
    let status: JobStatus

    var body: some View {
        // What the glyph means, for VoiceOver; a failure reads its error too.
        icon.accessibilityLabel(status.label)
    }

    @ViewBuilder private var icon: some View {
        switch status {
        case .pending:
            Image(systemName: "clock")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .running:
            ProgressView()
                .controlSize(.mini)
                .frame(width: 14, height: 14)

        // Not StatusGlyph, which hides itself: this glyph carries the row's status label.
        case .completed:
            Image(systemName: StatusRole.ready.systemImage)
                .font(.caption)
                .foregroundStyle(StatusRole.ready.color)

        case .failed:
            Image(systemName: StatusRole.error.systemImage)
                .font(.caption)
                .foregroundStyle(StatusRole.error.color)

        case .cancelled:
            Image(systemName: "stop.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private extension View {
    /// A failed job's row shows its error as a tooltip; other rows show none.
    @ViewBuilder
    func failureHelp(_ status: JobStatus) -> some View {
        if case let .failed(message) = status {
            help(message)
        } else {
            self
        }
    }
}

extension EnvironmentValues {
    /// Set by the main window as the queue inspector opens; the drawer clears it
    /// once it has focused its list.
    @Entry var queueFocusRequest: Binding<Bool>?
}
