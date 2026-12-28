import SwiftUI

/// What the menu bar can do in the frontmost main window. `ContentView`
/// publishes one with `focusedSceneValue`, so each command acts on the window
/// it was chosen in. Commands that work with no main window (Stop, Retry All
/// Failed Jobs, Show Queue, the unloads) read app-wide state instead (HIG-W2-03).
struct MainWindowActions {
    /// True while a sheet is up, whoever presented it (HIG-W4-09). Commands
    /// that change the form or start work wait until it closes; the sheet owns
    /// the keyboard meanwhile.
    var sheetIsUp: Bool
    var canGenerate: Bool
    var generate: () -> Void
    /// Generates `count` images with random seeds, as the batch button does.
    var generateBatch: (_ count: Int) -> Void
    /// The parameters are on screen (the user's choice, and room for them).
    var showingParams: Bool
    /// False on a screen too narrow for the parameters: Show Parameters can't work.
    var canToggleParams: Bool
    var toggleParams: () -> Void
    var showingQueue: Bool
    var toggleQueue: () -> Void
    /// Opens the Models window at the main window's model.
    var showModels: () -> Void
    /// True while the full-size viewer is up.
    var showingFullSize: Bool
    /// True while the viewer or Compare covers the window: the gallery's
    /// search and keys, the form and the queue are out of sight behind it.
    var overlayIsUp: Bool
    /// Opens the selected image in the viewer, or closes the viewer, whatever it
    /// shows (a running job's image too). Nil when neither can happen.
    var toggleFullSize: (() -> Void)?
    /// Nil while every family's seed is random.
    var clearFixedSeed: (() -> Void)?
    /// Puts the active form's steps, guidance, precision and size back to its
    /// model's built-in values. Nil when they already match (HIG-W9-01).
    var resetParameters: (() -> Void)?
    /// Asks before removing every family's finished jobs.
    var removeFinishedJobs: () -> Void
    /// New, Rename or Remove Profile: the window presents the sheet or dialog.
    var profileAction: (ProfileAction) -> Void
}

extension MainWindowActions {
    /// Nothing covers the window's content: no sheet, viewer or Compare. What
    /// would open a sheet, or act on a form out of sight, waits for this.
    var isFree: Bool {
        !sheetIsUp && !overlayIsUp
    }
}

/// One command a view offers the menu bar while it's on screen.
struct MenuBarAction {
    var perform: () -> Void
}

/// The gallery selection's commands for the Image menu (HIG-W2-05) and the
/// image context menus. The gallery publishes them while an image is selected;
/// each acts on the whole selection, as the context menu does on a selected image.
struct GalleryMenuActions {
    /// The previewed image: the menus check its flag and rating, and copy its
    /// prompt and seed.
    var item: GalleryItem
    /// How many images the commands act on: the menus' counted titles.
    var targetCount: Int
    var setFlag: (PickFlag?) -> Void
    var setRating: (Int) -> Void
    /// Nil when the board has no second image to compare with.
    var compare: (() -> Void)?
    var copyImages: () -> Void
    /// Nil when the image has no prompt.
    var copyPrompt: (() -> Void)?
    /// Nil when the image has no seed.
    var copySeed: (() -> Void)?
    var copyPaths: (_ relative: Bool) -> Void
    var export: () -> Void
    /// The selection as shareable files, for the Share items: made when a menu
    /// asks, not each time the gallery publishes its commands.
    var shareItems: () -> [OutgoingImage]
    var revealInFinder: () -> Void
    /// Nil when the image has no settings to replay (an upscale, or no sidecar).
    var applySettings: (() -> Void)?
    var remix: (() -> Void)?
    /// The active family's source input, when it has one: the menus' title.
    var sourceImage: SourceImageAction?
    /// Use as Edit Reference adds every image it acts on; Use as Img2Img Input,
    /// which takes one, the image clicked. Nil with no source input.
    var useAsSource: (() -> Void)?
    var upscale: () -> Void
    /// The boards a move can go to, Default first.
    var boards: [String]
    /// The folders the images it acts on are in: a folder is greyed out, or left
    /// out of a context menu, only when every one of them is already there.
    var selectedBoards: Set<String>
    var moveTo: (String) -> Void
    /// Move To ▸ New Folder…: asks for a name, then moves the images in.
    var newFolder: () -> Void
    var stripMetadata: () -> Void
    var moveToTrash: () -> Void
    /// The previewed image's folder: nil for Default, which can't be renamed or trashed.
    var renameFolder: (() -> Void)?
    var trashFolder: (() -> Void)?
}

/// The gallery's commands on one image alone, for the detail pane's menu: it
/// acts on the image it shows, not on the selection.
struct GalleryItemMenu {
    var actions: (GalleryItem) -> GalleryMenuActions
}

/// The previewed gallery image's own commands, from the detail pane.
struct ImageDetailActions {
    /// Nil when the image has no log.
    var showLog: (() -> Void)?
    /// Nil unless the image is an Ideogram 4 image with boxes, once loaded.
    var adjustBoxes: (() -> Void)?
}

/// The active family's image input: File ▸ Choose and Edit ▸ Paste as (HIG-W2-07, HIG-W2-14).
struct InputImageActions {
    /// The File menu's title for `choose`.
    var chooseTitle: LocalizedStringResource
    var choose: () -> Void
    /// The Edit menu's title for `paste`.
    var pasteTitle: LocalizedStringResource
    /// Nil while the clipboard holds no image.
    var paste: (() -> Void)?
}

/// Something a menu item shows or hides: the Models window's sidebar, the
/// Scenario Generator panel.
struct PanelToggle {
    var isShowing: Bool
    var toggle: () -> Void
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

/// Thumbnail size for the gallery's grid: View ▸ Zoom In and Zoom Out when no image
/// is open full size (HIG-W6-19). Each is nil at its end of the range.
struct GalleryZoomActions {
    var larger: (() -> Void)?
    var smaller: (() -> Void)?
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
    @Entry var galleryMenu: GalleryMenuActions?
    @Entry var galleryItemMenu: GalleryItemMenu?
    @Entry var imageDetail: ImageDetailActions?
    @Entry var inputImage: InputImageActions?
    @Entry var newGroup: MenuBarAction?
    @Entry var promptHistory: MenuBarAction?
    @Entry var promptTemplates: MenuBarAction?
    @Entry var scenarioGenerator: PanelToggle?
    @Entry var modelSwitch: ModelSwitchMenuContent?
    @Entry var modelsSidebar: PanelToggle?
    @Entry var deleteRejects: DeleteRejectsAction?
    @Entry var findInGallery: FindInGalleryAction?
    @Entry var imageZoom: ImageZoomActions?
    @Entry var galleryZoom: GalleryZoomActions?
}
