import AppKit

/// Whether a window has a sheet up, whoever presented it: the main window's own
/// sheets, a child view's (the LoRA picker's Add, a log, a template edit), an
/// alert, a confirmation dialog or an open panel. The menu bar's modality gate
/// reads it (HIG-W4-09), so no list of flags has to name every sheet.
@MainActor
@Observable
final class WindowSheetObserver {
    private(set) var hasSheet = false
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// Binds to the window hosting the view. Each window drives its own.
    func attach(to window: NSWindow) {
        guard window !== self.window else { return }
        removeObservers()
        self.window = window

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSWindow.willBeginSheetNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hasSheet = true }
        })
        // Read once the sheet has gone: a second sheet queued behind the first
        // keeps the window modal.
        observers.append(center.addObserver(
            forName: NSWindow.didEndSheetNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = Task { self?.refresh() }
            }
        })
        refresh()
    }

    private func refresh() {
        hasSheet = window?.attachedSheet != nil
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
