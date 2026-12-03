import Foundation
import Observation

/// The gate's hand-off: when every queue goes idle, starts the next family
/// that has waiting jobs. Owned by the app, not a window, so queued work keeps
/// draining with the main window closed, and after Generate ▸ Retry All
/// Failed Jobs from another window.
final class QueueHandOff {
    private let queues: () -> FamilyQueues
    private var wasRunning = false

    /// `queues` reads observable queue state; the hand-off follows its changes.
    init(queues: @escaping () -> FamilyQueues) {
        self.queues = queues
        watch()
    }

    private func watch() {
        let isRunning = withObservationTracking {
            queues().isAnyRunning
        } onChange: { [weak self] in
            // Fires once, before the change lands: read it on the next turn, then track again.
            Task { @MainActor in self?.watch() }
        }
        if wasRunning, !isRunning {
            queues().pump()
        }
        wasRunning = isRunning
    }
}
