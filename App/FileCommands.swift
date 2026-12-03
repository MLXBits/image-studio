import AppKit
import SwiftUI

/// The File menu (HIG-W2-14, HIG-W3-03): groups, the input image, the library
/// folder and profiles. The system's Close items follow.
struct FileCommands: Commands {
    let context: MenuBarContext

    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.newGroup) private var newGroup
    @FocusedValue(\.inputImage) private var inputImage

    var body: some Commands {
        // In place of New Window: the app has one main window (HIG-W2-17).
        CommandGroup(replacing: .newItem) {
            Button("New Group…") { newGroup?.perform() }
                .keyboardShortcut(KeyboardShortcutCatalog.newGroup)
                .disabled(newGroup == nil || !windowIsFree)
            Button(String(localized: inputImage?.chooseTitle ?? "Choose Input Image…")) { inputImage?.choose() }
                .keyboardShortcut(KeyboardShortcutCatalog.chooseInputImage)
                .disabled(inputImage == nil || !windowIsFree)
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Show Library Folder in Finder") {
                NSWorkspace.shared.open(URL(fileURLWithPath: context.settings.outputDir, isDirectory: true))
            }
            .disabled(context.settings.outputDir.isEmpty)
            Divider()
            // The toolbar's profile menu, for when the toolbar is hidden or customized.
            Menu("Profile") {
                ProfileMenuContent(
                    profiles: context.profiles,
                    onAction: window?.sheetIsUp == false ? window?.profileAction : nil,
                    onShowQueue: showQueueAction
                )
            }
            Divider()
        }
    }

    /// A main window is in front with nothing over its content.
    private var windowIsFree: Bool {
        guard let window else { return false }
        return !window.sheetIsUp && !window.overlayIsUp
    }

    /// Nil while another sheet is up: the queue is a sheet too.
    private var showQueueAction: (() -> Void)? {
        if let window, window.sheetIsUp, !window.showingQueue {
            return nil
        }
        return { showQueue() }
    }

    private func showQueue() {
        if let window {
            if !window.showingQueue {
                window.toggleQueue()
            }
        } else {
            context.requests.open(.queue, with: openWindow)
        }
    }
}
