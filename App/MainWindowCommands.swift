import AppKit
import SwiftUI

/// What the menu bar can do in the frontmost main window. `ContentView`
/// publishes one with `focusedSceneValue`, so each command acts on the window
/// it was chosen in, and is disabled when no main window is in front.
struct MainWindowActions {
    /// The selected gallery image's actions.
    struct ImageActions {
        var revealInFinder: () -> Void
        /// Nil when the image has no prompt.
        var copyPrompt: (() -> Void)?
        /// Nil when the image has no settings to apply (an upscale, or no sidecar).
        var applySettings: (() -> Void)?
        var upscale: () -> Void
    }

    /// True while a sheet is up. Commands that change the form or start work
    /// wait until it closes; the sheet owns the keyboard meanwhile.
    var sheetIsUp: Bool
    var canGenerate: Bool
    /// True while a job runs, so Generate reads as Add to Queue.
    var isGenerating: Bool
    var generate: () -> Void
    var batchCount: Int
    var generateBatch: () -> Void
    var stop: () -> Void
    var showingParams: Bool
    var toggleParams: () -> Void
    var showingQueue: Bool
    var toggleQueue: () -> Void
    var showNotepad: () -> Void
    /// Opens the Models window at the main window's model.
    var showModels: () -> Void
    /// True while the full-size viewer is up.
    var showingFullSize: Bool
    /// True while the viewer or Compare covers the window: the gallery's
    /// search and keys are out of sight behind it.
    var overlayIsUp: Bool
    /// Opens the selected image in the viewer, or closes the viewer, whatever it
    /// shows (a running job's image too). Nil when neither can happen.
    var toggleFullSize: (() -> Void)?
    var image: ImageActions?
}

/// Deletes every rejected image in the gallery, across boards. The gallery
/// publishes it only while there are rejects.
struct DeleteRejectsAction {
    var perform: () -> Void
}

/// Puts the cursor in the gallery's search field. The gallery publishes it.
struct FindInGalleryAction {
    var perform: () -> Void
}

/// Zoom for what the full-size viewer or Compare shows, published while one is up.
struct ImageZoomActions {
    var isZoomed: Bool
    var zoomIn: () -> Void
    var zoomOut: () -> Void
    /// Nil when no one scale shows the images at actual size.
    var actualSize: (() -> Void)?
    var zoomToFit: () -> Void
}

extension ImageZoomActions {
    /// The four commands acting on `zoom`, kept within `fit`; Actual Size only
    /// when `actualSize` is true.
    init(zoom: Binding<ImageZoomState>, fit: ImageZoomState.Fit, actualSize: Bool = true) {
        let toActualSize = { zoom.wrappedValue.zoomToActualSize(in: fit) }
        let toFit = { zoom.wrappedValue.reset() }
        self.init(
            isZoomed: zoom.wrappedValue.isZoomed,
            zoomIn: { zoom.wrappedValue.zoom(by: ImageZoomState.keyStep, toward: nil, in: fit) },
            zoomOut: { zoom.wrappedValue.zoom(by: 1 / ImageZoomState.keyStep, toward: nil, in: fit) },
            actualSize: actualSize ? toActualSize : nil,
            zoomToFit: toFit
        )
    }
}

extension FocusedValues {
    @Entry var mainWindow: MainWindowActions?
    @Entry var deleteRejects: DeleteRejectsAction?
    @Entry var findInGallery: FindInGalleryAction?
    @Entry var imageZoom: ImageZoomActions?
}

/// Generate, View and Image menu commands for the main window.
struct MainWindowCommands: Commands {
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.deleteRejects) private var deleteRejects
    @FocusedValue(\.findInGallery) private var findInGallery
    @FocusedValue(\.imageZoom) private var imageZoom

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find in Gallery") { findInGallery?.perform() }
                .keyboardShortcut(KeyboardShortcutCatalog.findInGallery)
                .disabled(findInGallery == nil || window?.sheetIsUp != false || window?.overlayIsUp != false)
        }
        CommandGroup(after: .toolbar) {
            Divider()
            Button(window?.showingParams == false ? "Show Params Panel" : "Hide Params Panel") {
                window?.toggleParams()
            }
            .keyboardShortcut(KeyboardShortcutCatalog.toggleParams)
            .disabled(window == nil || window?.sheetIsUp == true)
            Button(window?.showingQueue == true ? "Hide Queue" : "Show Queue") { window?.toggleQueue() }
                .keyboardShortcut(KeyboardShortcutCatalog.toggleQueue)
                // The queue is itself a sheet: ⌘K closes it again.
                .disabled(window == nil || (window?.sheetIsUp == true && window?.showingQueue != true))
            Button("Notepad") { window?.showNotepad() }
                .keyboardShortcut(KeyboardShortcutCatalog.showNotepad)
                .disabled(window == nil || window?.sheetIsUp == true)
            // Another window, so a sheet in this one doesn't block it.
            Button("Models…") { window?.showModels() }
                .keyboardShortcut(KeyboardShortcutCatalog.showModels)
                .disabled(window == nil)
            Divider()
            zoomItems
            Divider()
        }
        CommandMenu("Generate") {
            generateItems
        }
        CommandMenu("Image") {
            imageItems
        }
    }

    private var formIsFree: Bool {
        guard let window else { return false }
        return !window.sheetIsUp
    }

    @ViewBuilder private var generateItems: some View {
        Button(window?.isGenerating == true ? "Add to Queue" : "Generate") { window?.generate() }
            .keyboardShortcut(KeyboardShortcutCatalog.generate)
            .disabled(!formIsFree || window?.canGenerate != true)
        Button("Generate Batch of \(window?.batchCount ?? 0)") { window?.generateBatch() }
            .keyboardShortcut(KeyboardShortcutCatalog.generateBatch)
            .disabled(!formIsFree || window?.canGenerate != true)
        Button("Stop") { window?.stop() }
            .keyboardShortcut(KeyboardShortcutCatalog.stop)
            .disabled(window?.isGenerating != true)
    }

    /// While the full-size viewer or Compare is up (HIG-W7-11).
    @ViewBuilder private var zoomItems: some View {
        Button("Zoom In") { imageZoom?.zoomIn() }
            .keyboardShortcut(KeyboardShortcutCatalog.zoomIn)
            .disabled(imageZoom == nil)
        Button("Zoom Out") { imageZoom?.zoomOut() }
            .keyboardShortcut(KeyboardShortcutCatalog.zoomOut)
            .disabled(imageZoom?.isZoomed != true)
        Button("Actual Size") { imageZoom?.actualSize?() }
            .keyboardShortcut(KeyboardShortcutCatalog.actualSize)
            .disabled(imageZoom?.actualSize == nil)
        Button("Zoom to Fit") { imageZoom?.zoomToFit() }
            .keyboardShortcut(KeyboardShortcutCatalog.zoomToFit)
            .disabled(imageZoom?.isZoomed != true)
    }

    @ViewBuilder private var imageItems: some View {
        let image = window?.image
        Button(window?.showingFullSize == true ? "Close Full Size" : "View Full Size") { window?.toggleFullSize?() }
            .keyboardShortcut(KeyboardShortcutCatalog.viewFullSize)
            .disabled(window?.toggleFullSize == nil || window?.sheetIsUp == true)
        Divider()
        Button("Reveal in Finder") { image?.revealInFinder() }
            .keyboardShortcut(KeyboardShortcutCatalog.revealInFinder)
            .disabled(image == nil)
        Button("Copy Prompt") { image?.copyPrompt?() }
            .keyboardShortcut(KeyboardShortcutCatalog.copyPrompt)
            .disabled(image?.copyPrompt == nil)
        Divider()
        Button("Apply Settings") { image?.applySettings?() }
            .disabled(!formIsFree || image?.applySettings == nil)
        Button("Upscale…") { image?.upscale() }
            .disabled(!formIsFree || image == nil)
        Divider()
        // Lightroom's "Delete Rejected Photos" binding, kept on purpose. No
        // confirmation: ⌘Z puts the images back (HIG-W2-01).
        Button("Move Rejected Images to Trash") { deleteRejectsOrEditText() }
            .keyboardShortcut(KeyboardShortcutCatalog.deleteRejected)
            .disabled(!formIsFree || deleteRejects == nil)
    }

    /// ⌘⌫ typed in a text field deletes to the start of the line, as it does
    /// everywhere on the Mac; the menu takes the key before the field sees it.
    /// Chosen with the mouse, the item always deletes the rejects.
    private func deleteRejectsOrEditText() {
        if NSApp.currentEvent?.type == .keyDown,
           let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable {
            editor.deleteToBeginningOfLine(nil)
            return
        }
        deleteRejects?.perform()
    }
}

extension KeyboardShortcutCatalog {
    static let generate = Binding(key: .return, modifiers: .command)
    /// Generates `settings.batchShortcutCount` random seeds.
    static let generateBatch = Binding(key: .return, modifiers: [.command, .option])
    static let stop = Binding(key: ".", modifiers: .command)
    static let toggleQueue = Binding(key: "k", modifiers: .command)
    static let toggleParams = Binding(key: "s", modifiers: [.command, .control])
    static let showNotepad = Binding(key: "n", modifiers: [.command, .option])
    static let showModels = Binding(key: "m", modifiers: [.command, .shift])
    static let revealInFinder = Binding(key: "r", modifiers: [.command, .shift])
    static let copyPrompt = Binding(key: "c", modifiers: [.command, .shift])
    static let deleteRejected = Binding(key: .delete, modifiers: .command)
    /// Finder's Quick Look key.
    static let viewFullSize = Binding(key: "y", modifiers: .command)
    static let findInGallery = Binding(key: "f", modifiers: .command)

    static let generating = Section("Generating", [
        Entry("Generate, or add to the queue while a job runs", generate),
        Entry("Generate a batch (size set in Settings ▸ Generation)", generateBatch),
        Entry("Stop the running job", stop),
        Entry("Paste an image from the clipboard as the input image", pasteImage),
    ])

    static let windowLayout = Section("Window", [
        Entry("Search the gallery", findInGallery),
        Entry("Show or hide the params panel", toggleParams),
        Entry("Show or hide the queue", toggleQueue),
        Entry("Open the notepad", showNotepad),
        Entry("Open the Models window", showModels),
    ])

    static let imageMenu = Section("Selected Image", [
        Entry("View full size, or close the viewer", viewFullSize),
        Entry("Reveal in Finder", revealInFinder),
        Entry("Copy its prompt", copyPrompt),
    ])
}
