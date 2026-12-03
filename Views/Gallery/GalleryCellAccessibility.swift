import AppKit

/// How one gallery cell draws.
struct GalleryCellState: Equatable {
    /// The previewed image.
    var isSelected = false
    /// Part of a selection of several.
    var isInMultiSelection = false
    /// Several images are selected, so the rest dim.
    var dimsUnselected = false
    /// A context menu is open on this image, and it isn't the selection.
    var isMenuTarget = false
}

/// What a gallery cell's VoiceOver element can do, beyond being read.
protocol GalleryCellActions: AnyObject {
    /// VO-Space: selects the image, as a click does.
    func select(_ item: GalleryItem)
    /// Pick, Reject, rate, Compare and the rest, for the actions rotor.
    func customActions(for item: GalleryItem) -> [NSAccessibilityCustomAction]
    /// VO-Shift-M: the image's context menu.
    func showMenu(for item: GalleryItem, in view: NSView)
}

/// A gallery cell's view, and its one VoiceOver element (HIG-W7-04): an image
/// named by its prompt, model and size, then its flag and rating, with the
/// culling keys as actions. The SwiftUI it hosts is hidden from VoiceOver.
final class GalleryCellView: NSView {
    var item: GalleryItem?
    /// In the selection.
    var isChosen = false
    /// The previewed image: where VoiceOver goes when the keyboard moves the
    /// selection, while the grid has the keyboard.
    var isAnchor = false
    weak var actions: (any GalleryCellActions)?

    /// Nil for a cell waiting in the reuse pool, which has no superview.
    private var enclosingCollectionView: NSCollectionView? {
        var view = superview
        while let current = view {
            if let collection = current as? NSCollectionView {
                return collection
            }
            view = current.superview
        }
        return nil
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .image
    }

    /// Worked out when VoiceOver asks, not for every cell the grid lays out.
    override func accessibilityLabel() -> String? {
        item.map {
            GalleryCellAccessibility.label(
                description: ImageMetadataInfo(galleryItem: $0).imageDescription, flag: $0.flag, rating: $0.rating
            )
        }
    }

    override func isAccessibilitySelected() -> Bool {
        isChosen
    }

    override func isAccessibilityFocused() -> Bool {
        isAnchor && window?.firstResponder === enclosingCollectionView
    }

    override func accessibilityChildren() -> [Any]? {
        nil
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let item, let actions else { return nil }
        return actions.customActions(for: item)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let item, let actions else { return false }
        actions.select(item)
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let item, let actions else { return false }
        actions.showMenu(for: item, in: self)
        return true
    }
}

/// What VoiceOver says for a gallery cell.
enum GalleryCellAccessibility {
    /// The image's description, then its flag and its rating, when it has them.
    static func label(description: String, flag: PickFlag?, rating: Int) -> String {
        var parts = [description]
        switch flag {
        case .pick: parts.append(String(localized: "Picked", comment: "VoiceOver: a gallery image flagged as a pick"))
        case .reject: parts.append(String(localized: "Rejected", comment: "VoiceOver: a gallery image flagged as a reject"))
        case nil: break
        }
        if rating > 0 {
            parts.append(String(localized: "\(rating) stars", comment: "VoiceOver: a gallery image's star rating"))
        }
        return parts.joined(separator: ", ")
    }
}
