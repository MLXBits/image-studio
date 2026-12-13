import AppKit
import SwiftUI

/// The Edit, View and Window menu items for the main window. File, Generate
/// and Image have their own command sets.
struct MainWindowCommands: Commands {
    let context: MenuBarContext

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.findInGallery) private var findInGallery
    @FocusedValue(\.inputImage) private var inputImage
    @FocusedValue(\.imageZoom) private var imageZoom
    @FocusedValue(\.galleryZoom) private var galleryZoom
    @FocusedValue(\.modelsSidebar) private var modelsSidebar

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            // "Paste as", in the standard table: Edit ▸ Paste stays text-only, so
            // ⌘V in the prompt never sets an image (HIG-W2-07).
            Button(String(localized: inputImage?.pasteTitle ?? "Paste as Input Image")) { inputImage?.paste?() }
                .keyboardShortcut(KeyboardShortcutCatalog.pasteImage)
                .disabled(inputImage?.paste == nil || window?.isFree != true)
            Divider()
            Button("Find in Gallery") { findInGallery?.perform() }
                .keyboardShortcut(KeyboardShortcutCatalog.findInGallery)
                .disabled(findInGallery == nil || window?.isFree != true)
        }
        CommandGroup(after: .toolbar) {
            Divider()
            sidebarItem
            Button(window?.showingQueue == true ? "Hide Queue" : "Show Queue") { toggleQueue() }
                .keyboardShortcut(KeyboardShortcutCatalog.toggleQueue)
                // With no main window, it opens one on the queue.
                .disabled(window?.isFree == false)
            Divider()
            zoomItems
            Divider()
        }
        // Windows belong in the Window menu (HIG-W2-11).
        CommandGroup(before: .windowList) {
            // Other windows, so a sheet in the main one doesn't block them. Each key
            // opens its window, or closes it when open, as ⌥⌘G does the Scenario
            // Generator. Not opened over the viewer, which owns the screen: they
            // would open on another Space. Closing is fine.
            Button(context.openWindows.models ? "Close Models" : "Models") { toggleModels() }
                .keyboardShortcut(KeyboardShortcutCatalog.showModels)
                .disabled(window?.overlayIsUp == true && !context.openWindows.models)
            Button(context.openWindows.notepad ? "Close Notepad" : "Show Notepad") { toggleNotepad() }
                .keyboardShortcut(KeyboardShortcutCatalog.showNotepad)
                .disabled(window?.overlayIsUp == true && !context.openWindows.notepad)
            Divider()
        }
    }

    /// ⌥⌘P: the parameters pane in the main window. ⌃⌘S: the sidebar in the Models
    /// window, which has the system's split view (HIG-W1-02, HIG-W1-16, HIG-W2-11).
    @ViewBuilder private var sidebarItem: some View {
        if window == nil, let modelsSidebar {
            Button(modelsSidebar.isShowing ? "Hide Sidebar" : "Show Sidebar") { modelsSidebar.toggle() }
                .keyboardShortcut(KeyboardShortcutCatalog.toggleSidebar)
        } else {
            Button(window?.showingParams == false ? "Show Parameters" : "Hide Parameters") { window?.toggleParams() }
                .keyboardShortcut(KeyboardShortcutCatalog.toggleParams)
                .disabled(window?.isFree != true || window?.canToggleParams != true)
        }
    }

    /// While the full-size viewer or Compare is up (HIG-W7-11).
    /// The gallery's thumbnail zoom, while the main window takes commands.
    private var thumbnailZoom: GalleryZoomActions? {
        window?.isFree == true ? galleryZoom : nil
    }

    @ViewBuilder private var zoomItems: some View {
        // The viewer's zoom while one is up; otherwise the gallery's thumbnail size,
        // as in Photos (HIG-W6-19).
        Button("Zoom In") { imageZoom.map { $0.zoomIn() } ?? thumbnailZoom?.larger?() }
            .keyboardShortcut(KeyboardShortcutCatalog.zoomIn)
            .disabled(imageZoom == nil && thumbnailZoom?.larger == nil)
        Button("Zoom Out") { imageZoom.map { $0.zoomOut() } ?? thumbnailZoom?.smaller?() }
            .keyboardShortcut(KeyboardShortcutCatalog.zoomOut)
            .disabled(imageZoom.map { !$0.isZoomed } ?? (thumbnailZoom?.smaller == nil))
        Button("Actual Size") { imageZoom?.actualSize?() }
            .keyboardShortcut(KeyboardShortcutCatalog.actualSize)
            .disabled(imageZoom?.actualSize == nil)
        Button("Zoom to Fit") { imageZoom?.zoomToFit() }
            .keyboardShortcut(KeyboardShortcutCatalog.zoomToFit)
            .disabled(imageZoom?.isZoomed != true)
    }

    /// With no main window in front, opens it with the queue showing.
    private func toggleQueue() {
        if let window {
            window.toggleQueue()
        } else {
            context.requests.open(.queue, with: openWindow)
        }
    }

    private func toggleNotepad() {
        if context.openWindows.notepad {
            dismissWindow(id: NotepadView.windowID)
        } else {
            openWindow(id: NotepadView.windowID)
        }
    }

    private func toggleModels() {
        if context.openWindows.models {
            dismissWindow(id: ModelManagerView.windowID)
        } else if let window {
            window.showModels()
        } else {
            openWindow(id: ModelManagerView.windowID)
        }
    }
}

extension KeyboardShortcutCatalog {
    static let generate = Binding(key: .return, modifiers: .command)
    /// Generates `settings.batchShortcutCount` random seeds.
    static let generateBatch = Binding(key: .return, modifiers: [.command, .option])
    /// Stops the running job and cancels every pending one, in every family.
    static let stopAll = Binding(key: ".", modifiers: .command)
    static let toggleQueue = Binding(key: "k", modifiers: .command)
    /// Not ⌃⌘S: the parameters pane is a fixed column, not a sidebar (HIG-W1-02).
    static let toggleParams = Binding(key: "p", modifiers: [.command, .option])
    /// The system's Show Sidebar key, for the Models window's sidebar.
    static let toggleSidebar = Binding(key: "s", modifiers: [.command, .control])
    /// Kept though it adds ⌥ to ⌘N: the app has no New command (HIG-W2-08).
    static let showNotepad = Binding(key: "n", modifiers: [.command, .option])
    /// Kept though it adds ⇧ to ⌘M: both act on windows (HIG-W2-08).
    static let showModels = Binding(key: "m", modifiers: [.command, .shift])
    static let revealInFinder = Binding(key: "r", modifiers: [.command, .shift])
    /// Kept though the standard table gives ⇧⌘C to the Colors window: the app
    /// has no Format menu, so no Colors window (HIG-W2-08).
    static let copyPrompt = Binding(key: "c", modifiers: [.command, .shift])
    /// Photos' Export key.
    static let export = Binding(key: "e", modifiers: [.command, .shift])
    static let deleteRejected = Binding(key: .delete, modifiers: .command)
    /// Finder's Quick Look key.
    static let viewFullSize = Binding(key: "y", modifiers: .command)
    static let findInGallery = Binding(key: "f", modifiers: .command)
    /// "Paste as", in the standard table.
    static let pasteImage = Binding(key: "v", modifiers: [.command, .shift])
    /// Finder's New Folder key.
    static let newGroup = Binding(key: "n", modifiers: [.command, .shift])
    /// The standard Open key.
    static let chooseInputImage = Binding(key: "o", modifiers: .command)
    static let showScenarioGenerator = Binding(key: "g", modifiers: [.command, .option])

    static let generating = Section("Generating", [
        Entry("Generate, or add to the queue while a job runs", generate),
        Entry("Generate a batch (size set in Settings ▸ Generation)", generateBatch),
        Entry("Stop the running job and cancel all pending jobs", stopAll),
        Entry("Choose an input image", chooseInputImage),
        Entry("Paste an image from the clipboard as the input image", pasteImage),
        Entry("Show or hide the Scenario Generator", showScenarioGenerator),
    ])

    static let windowLayout = Section("Window", [
        Entry("Search the gallery", findInGallery),
        Entry("Larger gallery thumbnails", zoomIn),
        Entry("Smaller gallery thumbnails", zoomOut),
        Entry("Show or hide the parameters", toggleParams),
        Entry("Show or hide the Models window's sidebar", toggleSidebar),
        Entry("Show or hide the queue", toggleQueue),
        Entry("Open or close the notepad", showNotepad),
        Entry("Open or close the Models window", showModels),
    ])

    static let imageMenu = Section("Selected Image", [
        Entry("View full size, or close the viewer", viewFullSize),
        Entry("Show in Finder", revealInFinder),
        Entry("Copy its prompt", copyPrompt),
        Entry("Export…", export),
        Entry("New folder (any selected images move into it)", newGroup),
    ])
}
