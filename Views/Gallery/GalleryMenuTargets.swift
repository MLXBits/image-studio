import Foundation

/// Which images a context menu's commands act on.
nonisolated enum GalleryMenuScope {
    /// The grid's and the Image menu's: the whole selection when the image is in
    /// it, otherwise the image alone (HIG-W6-04).
    case selection
    /// The detail pane's: the image it shows, and nothing else. The selection can
    /// hold images a filter hides or a closed folder holds, out of sight there.
    case item

    /// Whether the commands on the image `id` take the whole `selection`.
    func takesSelection(_ id: UUID, selection: Set<UUID>) -> Bool {
        self == .selection && selection.contains(id)
    }
}

/// What the New Folder dialog does with the folder it makes.
nonisolated enum NewFolderTarget: Equatable {
    /// The "+" button, Move To ▸ New Folder… and the Image menu: the selection
    /// moves in, and with nothing selected the folder is made empty.
    case selection
    /// Empty grid space and the Default folder's header: an empty folder,
    /// whatever is selected.
    case empty
    /// The detail pane's Move To ▸ New Folder…: the shown image moves in.
    case images(Set<UUID>)

    /// The images that move into the new folder; none makes it empty.
    func imagesToMove(selection: Set<UUID>) -> Set<UUID> {
        switch self {
        case .selection: selection
        case .empty: []
        case let .images(ids): ids
        }
    }
}

/// The image Compare pairs with the one it opens on.
enum GalleryCompare {
    /// Another selected image, from any folder, when `anchor` is one of two or
    /// more selected and `scope` takes the selection (the grid, the Image menu,
    /// the C key). Otherwise `anchor`'s next image in its folder, or the previous
    /// one at the folder's end. `shown` is the grid's images, in grid order.
    static func candidate(
        for anchor: GalleryItem, selection: Set<UUID>, scope: GalleryMenuScope, shown: [GalleryItem]
    ) -> GalleryItem? {
        if selection.count >= 2, scope.takesSelection(anchor.id, selection: selection),
           let other = shown.first(where: { selection.contains($0.id) && $0.id != anchor.id }) {
            return other
        }
        let folder = shown.filter { $0.board == anchor.board }
        guard let index = folder.firstIndex(where: { $0.id == anchor.id }) else { return nil }
        if index + 1 < folder.count {
            return folder[index + 1]
        }
        return index > 0 ? folder[index - 1] : nil
    }
}
