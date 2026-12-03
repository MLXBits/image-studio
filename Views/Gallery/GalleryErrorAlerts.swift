import SwiftUI

/// The gallery's one failure alert (HIG-W4-15), shown while ``GalleryStore/alert``
/// is set and cleared when dismissed. Kept out of ``GenerationGalleryView``'s
/// body, whose modifier chain is already near the type checker's limit.
struct GalleryErrorAlerts: ViewModifier {
    @Environment(GalleryStore.self) private var gallery

    func body(content: Content) -> some View {
        @Bindable var gallery = gallery
        content.errorAlert($gallery.alert)
    }
}
