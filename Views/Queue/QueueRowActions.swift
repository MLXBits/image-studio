import SwiftUI

/// A queue row's right-click menu, shared by every family's drawer: Duplicate,
/// Retry or Run Next, then Cancel for a job still to run or Remove for a finished
/// one. Retry All Failed acts on every row, so it sits in the drawer's footer.
/// Only waiting rows can be dragged to reorder (the drawer's `.onMove` calls
/// ``ProfileScopedJobStore/movePending(fromOffsets:toOffset:)``).
private struct QueueRowActions<Store: ProfileScopedJobStore>: ViewModifier where Store.PersistedJob: QueueListedJob {
    let job: Store.PersistedJob
    let store: Store
    /// Nil for a family whose jobs cannot be copied (SeedVR2 upscales).
    let duplicate: (() -> Void)?
    /// The drawer's cancel, for a waiting or running job; nil for a finished one.
    let cancel: (() -> Void)?
    /// Starts the next job when the runner is idle.
    let start: () -> Void

    /// Duplicate, Retry or Run Next is above Cancel or Remove, so a divider goes between.
    private var hasFirstGroup: Bool {
        switch job.status {
        case .failed, .cancelled, .pending: true
        case .running, .completed: duplicate != nil
        }
    }

    func body(content: Content) -> some View {
        content
            .moveDisabled(job.status != .pending)
            .contextMenu {
                if let duplicate {
                    Button("Duplicate") {
                        duplicate()
                        start()
                    }
                }
                switch job.status {
                case .failed, .cancelled:
                    Button("Retry") {
                        store.restart(job)
                        start()
                    }
                case .pending:
                    Button("Run Next") {
                        store.moveToFront(job)
                        start()
                    }
                default:
                    EmptyView()
                }
                if hasFirstGroup {
                    Divider()
                }
                if let cancel {
                    Button("Cancel", action: cancel)
                }
                if job.status.isTerminal {
                    Button("Remove") { store.remove(job) }
                }
            }
    }
}

extension View {
    /// The queue row menu. `duplicate` is nil for a family whose jobs cannot be
    /// copied (SeedVR2); see ``FamilyQueueDrawerView``'s two initializers. `cancel`
    /// is the drawer's, for a waiting or running job.
    func queueRowActions<Store: ProfileScopedJobStore>(
        _ job: Store.PersistedJob,
        in store: Store,
        duplicate: (() -> Void)?,
        cancel: (() -> Void)?,
        start: @escaping () -> Void
    ) -> some View where Store.PersistedJob: QueueListedJob {
        modifier(QueueRowActions(job: job, store: store, duplicate: duplicate, cancel: cancel, start: start))
    }
}
