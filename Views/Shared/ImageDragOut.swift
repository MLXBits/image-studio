import SwiftUI

extension View {
    /// Lets the image be dragged out of the app: to Finder, Mail, a chat. With
    /// `removeSettings` the receiver gets a clean copy; a drop back onto the app
    /// still resolves to the original (``OutgoingImages/itemProvider(for:removeSettings:)``).
    ///
    /// - Parameters:
    ///   - path: the image's file. Nil, there is nothing to drag.
    ///   - enabled: false where a drag already means something, as a pan when zoomed.
    @ViewBuilder
    func dragsOut(path: String?, removeSettings: Bool, enabled: Bool = true) -> some View {
        if enabled, let path {
            onDrag { OutgoingImages.itemProvider(for: path, removeSettings: removeSettings) }
        } else {
            self
        }
    }
}
