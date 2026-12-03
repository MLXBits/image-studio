import AppKit
import SwiftUI

/// The Image menu: every command the gallery's context menu, keys and detail
/// pane offer for the selection (HIG-W2-05). Each acts on the whole selection,
/// as the context menu does on a selected image.
struct ImageCommands: Commands {
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.galleryMenu) private var gallery
    @FocusedValue(\.imageDetail) private var detail
    @FocusedValue(\.deleteRejects) private var deleteRejects
    @FocusedValue(\.newGroup) private var newGroup

    var body: some Commands {
        CommandMenu("Image") {
            viewItems
            Divider()
            cullItems
            Divider()
            copyItems
            Divider()
            replayItems
            Divider()
            fileItems
        }
    }

    /// A main window is in front with no sheet up.
    private var formIsFree: Bool {
        guard let window else { return false }
        return !window.sheetIsUp
    }

    @ViewBuilder private var viewItems: some View {
        Button(window?.showingFullSize == true ? "Close Full Size" : "View Full Size") { window?.toggleFullSize?() }
            .keyboardShortcut(KeyboardShortcutCatalog.viewFullSize)
            .disabled(window?.toggleFullSize == nil || window?.sheetIsUp == true)
        Button("Compare") { gallery?.compare?() }
            .disabled(!formIsFree || gallery?.compare == nil)
        Button("Show Log") { detail?.showLog?() }
            .disabled(!formIsFree || detail?.showLog == nil)
        Button("Adjust Boxes…") { detail?.adjustBoxes?() }
            .disabled(!formIsFree || detail?.adjustBoxes == nil)
    }

    /// The gallery's P, X, U and 0–5 keys, which the menus can't show: a bare
    /// key equivalent would fire while typing in a text field.
    @ViewBuilder private var cullItems: some View {
        Menu("Flag") {
            if let gallery {
                FlagPicker(flag: gallery.item.flag) { gallery.setFlag($0) }
            }
        }
        .disabled(gallery == nil)
        Menu("Rating") {
            if let gallery {
                RatingPicker(rating: gallery.item.rating) { gallery.setRating($0) }
            }
        }
        .disabled(gallery == nil)
    }

    @ViewBuilder private var copyItems: some View {
        Button("Copy Image") { gallery?.copyImages() }
            .disabled(gallery == nil)
        Button("Copy Prompt") { gallery?.copyPrompt?() }
            .keyboardShortcut(KeyboardShortcutCatalog.copyPrompt)
            .disabled(gallery?.copyPrompt == nil)
        Button("Copy Seed") { gallery?.copySeed?() }
            .disabled(gallery?.copySeed == nil)
        Menu("Copy Path") {
            Button("Relative") { gallery?.copyPaths(true) }
            Button("Absolute") { gallery?.copyPaths(false) }
        }
        .disabled(gallery == nil)
        Button("Reveal in Finder") { gallery?.revealInFinder() }
            .keyboardShortcut(KeyboardShortcutCatalog.revealInFinder)
            .disabled(gallery == nil)
    }

    @ViewBuilder private var replayItems: some View {
        Button("Apply Settings") { gallery?.applySettings?() }
            .disabled(!formIsFree || gallery?.applySettings == nil)
        Button("Remix (new seed)") { gallery?.remix?() }
            .disabled(!formIsFree || gallery?.remix == nil)
        if let gallery, let source = gallery.sourceImage {
            Button(source.input.title) { source.use(gallery.item.path) }
                .disabled(!formIsFree)
        }
        Button("Upscale…") { gallery?.upscale() }
            .disabled(!formIsFree || gallery == nil)
    }

    @ViewBuilder private var fileItems: some View {
        Menu("Move To") {
            if let gallery {
                ForEach(gallery.boards, id: \.self) { board in
                    Button(board) { gallery.moveTo(board) }
                        .disabled(board == gallery.item.board)
                }
            }
            Divider()
            Button("New Group…") { newGroup?.perform() }
                .disabled(newGroup == nil)
        }
        .disabled(!formIsFree || gallery == nil)
        Button("Strip Metadata") { gallery?.stripMetadata() }
            .disabled(!formIsFree || gallery == nil)
        Button("Move to Trash") { gallery?.moveToTrash() }
            .disabled(!formIsFree || gallery == nil)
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
