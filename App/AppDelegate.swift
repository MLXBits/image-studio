import AppKit
import UserNotifications

/// AppKit hooks SwiftUI doesn't expose.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// What quitting would stop. The app sets it once its stores exist; until
    /// then nothing can be running.
    var workInProgress: () -> QuitPrompt.Work = { QuitPrompt.Work(generating: false, downloads: 0) }
    /// Set once the main window first appears; nil until then, which leaves
    /// the Dock menu with the system's items only.
    var dockMenu: DockMenuModel?
    /// Opens the main window on a request. Set once the main window first
    /// appears; a notification clicked before then waits in ``pendingOpen``.
    var openMainWindow: ((MainWindowRequests.Request) -> Void)? {
        didSet {
            guard let openMainWindow, let pendingOpen else { return }
            self.pendingOpen = nil
            openMainWindow(pendingOpen)
        }
    }

    private var pendingOpen: MainWindowRequests.Request?
    /// The notification center's delegate, which it holds weakly.
    private var notificationClicks: NotificationClicks?

    func applicationWillFinishLaunching(_: Notification) {
        // Writes to a dead subprocess's stdin must return EPIPE so the catch runs, instead of killing the app.
        signal(SIGPIPE, SIG_IGN)
        // Before launch ends, so a click that launched the app still arrives (HIG-W5-15).
        guard !TestHost.isActive else { return }
        let clicks = NotificationClicks { [weak self] request in self?.openFromNotification(request) }
        notificationClicks = clicks
        UNUserNotificationCenter.current().delegate = clicks
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard !TestHost.isActive else { return }
        // Copies handed to other apps last session; nothing is reading them now,
        // but the clipboard may still hold one. One handed over since launch may be
        // read, and the purge runs in the background.
        let launch = NSRunningApplication.current.launchDate ?? Date()
        // Only a clipboard holding one of the app's copies is read: reading another
        // app's contents can ask the user's permission.
        let general = NSPasteboard.general
        let holdsACopy = general.types?.contains(OutgoingImages.clipboardCopyType) == true
        let onClipboard = holdsACopy
            ? general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            : []
        Task.detached(priority: .utility) { OutgoingImages.purge(before: launch, keeping: onClipboard) }
    }

    /// Closing the main window doesn't quit: queued jobs and model downloads keep
    /// running, and Window ▸ MLXBits Image Studio reopens it (App Review, guideline 4).
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }

    /// Progress, Stop and Show Queue, with or without a window (HIG-W2-04).
    func applicationDockMenu(_: NSApplication) -> NSMenu? {
        dockMenu.map { DockMenu.menu(for: $0) }
    }

    /// Quitting throws a running generation away, and the file each download
    /// was writing starts over next launch, so ask first. ⌘Q is the only way out, since closing the
    /// window keeps the app running (HIG-W1-08).
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard let text = QuitPrompt.text(for: workInProgress()) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = text.message
        alert.informativeText = text.info
        alert.addButton(withTitle: String(localized: "Quit", comment: "Quit alert: quits anyway"))
        alert.addButton(withTitle: String(localized: "Cancel", comment: "Quit alert: keeps the app open"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    /// Opens the main window on a clicked notification's request, or keeps it
    /// until the window first appears.
    func openFromNotification(_ request: MainWindowRequests.Request) {
        if let openMainWindow {
            openMainWindow(request)
        } else {
            pendingOpen = request
        }
    }
}

/// The question ⌘Q asks while work would be lost, naming what quitting stops.
enum QuitPrompt {
    struct Work: Equatable {
        var generating: Bool
        /// Model downloads running now: weights in the Models window, and the
        /// local Gemma model. Files a download finished stay in the cache; the
        /// partial one is removed at the next launch.
        var downloads: Int
    }

    /// The alert's title and text, or nil when quitting loses nothing.
    static func text(for work: Work) -> (message: String, info: String)? {
        let downloads = work.downloads
        switch (work.generating, downloads > 0) {
        case (false, false):
            return nil
        case (true, false):
            return (
                String(localized: "Quit while an image is generating?", comment: "Quit alert title"),
                String(localized: "Quitting stops the current generation.", comment: "Quit alert text")
            )
        case (false, true):
            return (
                String(localized: "Quit while \(downloads) downloads are running?", comment: "Quit alert title: model downloads"),
                String(
                    localized: "Quitting stops \(downloads) downloads. The files they were writing start over the next time.",
                    comment: "Quit alert text: model downloads"
                )
            )
        case (true, true):
            return (
                String(localized: "Quit while work is in progress?", comment: "Quit alert title: a generation and downloads"),
                String(
                    localized: """
                    Quitting stops the current generation and \(downloads) downloads. \
                    The files they were writing start over the next time.
                    """,
                    comment: "Quit alert text: a generation and model downloads"
                )
            )
        }
    }
}
