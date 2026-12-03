import AppKit
import SwiftUI

/// What the Dock menu, or the menu bar with no main window in front, asks the
/// main window to show. The window opens if it was closed, and shows it once
/// it appears (HIG-W2-03, HIG-W2-04).
@Observable
final class MainWindowRequests {
    enum Request: Equatable {
        case queue
        case notepad
    }

    /// Taken by the main window when it appears, or at once if it's open.
    var pending: Request?

    func open(_ request: Request, with openWindow: OpenWindowAction) {
        pending = request
        openWindow(id: MLXBitsImageStudioApp.mainWindowID)
        NSApp.activate()
    }
}

/// App-wide state the menu bar reads, so its commands work whichever window
/// is in front, or with none open.
struct MenuBarContext {
    let settings: AppSettings
    let queues: FamilyQueues
    let profiles: ProfileStore
    let backendModels: BackendModelStore
    let driver: MfluxDriverController
    let requests: MainWindowRequests
}

/// Hands ``AppDelegate`` the Dock menu's actions once the main window appears,
/// with the app's way to reopen that window.
struct DockMenuInstaller: ViewModifier {
    let delegate: AppDelegate
    let queues: FamilyQueues
    let imagesLeft: () -> Int
    let requests: MainWindowRequests

    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            delegate.dockMenu = DockMenuModel(
                isRunning: { queues.isAnyRunning },
                imagesLeft: imagesLeft,
                stop: { queues.stopAll() },
                showQueue: { requests.open(.queue, with: openWindow) }
            )
        }
    }
}

/// What the Dock menu acts on. The app hands one to ``AppDelegate`` once the
/// main window first appears; it keeps working after the window closes.
struct DockMenuModel {
    var isRunning: () -> Bool
    var imagesLeft: () -> Int
    var stop: () -> Void
    var showQueue: () -> Void
}

/// The Dock menu (HIG-W2-04): a progress line and Stop while a job runs, and
/// Show Queue. Each has a twin in the menu bar: Generate ▸ Stop and View ▸ Show Queue.
enum DockMenu {
    /// The progress line, or nil when nothing runs.
    static func status(isRunning: Bool, imagesLeft: Int) -> String? {
        guard isRunning else { return nil }
        guard imagesLeft > 0 else {
            return String(localized: "Generating", comment: "Dock menu: a job is finishing")
        }
        return String(localized: "Generating: \(imagesLeft) images left", comment: "Dock menu: progress while a job runs")
    }

    static func menu(for model: DockMenuModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let isRunning = model.isRunning()
        if let status = status(isRunning: isRunning, imagesLeft: model.imagesLeft()) {
            let line = NSMenuItem(title: status, action: nil, keyEquivalent: "")
            line.isEnabled = false
            menu.addItem(line)
            menu.addItem(NSMenuItem(title: String(localized: "Stop", comment: "Stops the running job"), perform: model.stop))
            menu.addItem(.separator())
        }
        menu.addItem(NSMenuItem(title: String(localized: "Show Queue", comment: "Opens the queue"), perform: model.showQueue))
        return menu
    }
}
