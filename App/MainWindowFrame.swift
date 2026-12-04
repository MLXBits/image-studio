import AppKit

/// The main window's frame and its screen's visible frame. The pane row reads the
/// screen's width (the preview yields for the queue on a tight one), and showing the
/// parameters or opening the queue can move the window (HIG-W1-05).
@MainActor
@Observable
final class MainWindowFrame {
    /// The visible frame of the window's screen: without the menu bar and the Dock.
    private(set) var visibleFrame: CGRect?
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// The window's frame now. Not observed: the pane row's width, which is, follows it.
    var frame: CGRect? {
        window?.frame
    }

    /// Binds to the window hosting the view, as ``WindowSheetObserver`` does.
    func attach(to window: NSWindow) {
        guard window !== self.window else { return }
        removeObservers()
        self.window = window

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSWindow.didChangeScreenNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        // A resolution change or a Dock that moves changes the visible frame too.
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        refresh()
    }

    /// Moves or resizes the window, animated. Not in full screen, which owns its frame.
    func setFrame(_ rect: CGRect) {
        guard let window, !window.styleMask.contains(.fullScreen), rect != window.frame else { return }
        window.setFrame(rect, display: true, animate: true)
    }

    /// Once the window stops growing (the queue's inspector animates it wider), shifts it
    /// back inside its screen: AppKit grows it rightward, past the screen's edge.
    func keepOnScreenOnceSettled() async {
        var last = window?.frame
        for _ in 0 ..< 15 {
            try? await Task.sleep(for: .milliseconds(100))
            let now = window?.frame
            if now == last {
                break
            }
            last = now
        }
        guard let frame = window?.frame, let visibleFrame else { return }
        setFrame(PaneLayout.frameOnScreen(frame, visibleFrame: visibleFrame))
    }

    private func refresh() {
        visibleFrame = window?.screen?.visibleFrame
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
