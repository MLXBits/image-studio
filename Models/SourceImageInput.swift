import Foundation

/// The input a gallery or preview image goes into when the user picks it as a
/// source: the active model's img2img image, or its edit-reference list. The
/// active model decides, not the image's: any image can be a source, and it
/// goes where the form the user is looking at takes one.
enum SourceImageInput: Equatable {
    case img2img, editReference

    /// The source-image input of `selection`, the model the picker generates with
    /// (a custom checkpoint follows the variant it loads as). FLUX.2 has both, and
    /// its edit mode takes references. FLUX 3 and Qwen-Image 2.1 have no img2img,
    /// so they always take a reference, and using one turns their Edit mode on.
    /// A custom Flux checkpoint's form has no Generate/Edit switch, so the item
    /// must not turn its Edit mode on: outside it, a custom FLUX 3 takes nothing.
    /// Ideogram 4 has none.
    static func forActive(_ selection: ModelSelection, fluxEditMode: Bool) -> Self? {
        let variant = selection.variant
        return switch variant.family {
        case .flux:
            if fluxEditMode {
                .editReference
            } else if variant.isFlux3 {
                selection.isCustom ? nil : .editReference
            } else {
                .img2img
            }
        case .krea2, .zimage: .img2img
        case .qwen21: .editReference
        case .ideogram4, .seedvr2, .kandinsky: nil
        }
    }

    /// The menu item's title.
    var title: String {
        switch self {
        case .img2img: String(localized: "Use as Image-to-Image Source", comment: "Menu item")
        case .editReference: "Use as Edit Reference"
        }
    }

    /// The icon button's help text and accessibility label.
    var help: String {
        switch self {
        case .img2img: String(localized: "Use as image-to-image source", comment: "Icon button help and accessibility label")
        case .editReference: "Add as an edit reference"
        }
    }
}

/// The active family's source-image item, ready for a menu or a button: which
/// input it fills, and what choosing it does with images' paths.
struct SourceImageAction {
    let input: SourceImageInput
    /// Feeds the input `paths`: an edit-reference list takes them all, in order;
    /// img2img takes the first.
    let useAll: ([String]) -> Void

    func use(_ path: String) {
        useAll([path])
    }
}
