import AppKit
import SwiftUI

/// What an image well's thumbnail answers to once it has keyboard focus
/// (HIG-W6-11: "After selecting an image well, people can copy and paste its
/// image or delete it."): Edit ▸ Copy, Edit ▸ Paste, and Delete.
extension View {
    /// - Parameters:
    ///   - path: the image the thumbnail shows; Copy hands over a clean copy of it
    ///     when `removeSettings` is on, as every other way out of the app does.
    ///   - label: what VoiceOver reads for the focused thumbnail.
    ///   - onPaste: replaces or adds an image from the clipboard; nil when it holds none.
    ///   - onDelete: removes the image from the well.
    func wellThumbnailCommands(
        path: String, removeSettings: Bool, label: Text,
        onPaste: (() -> Void)?, onDelete: @escaping () -> Void
    ) -> some View {
        focusable()
            .accessibilityLabel(label)
            .onCopyCommand {
                OutgoingImages.file(for: path, removeSettings: removeSettings)
                    .flatMap { NSItemProvider(contentsOf: $0) }
                    .map { [$0] } ?? []
            }
            // Edit ▸ Paste is enabled only when the well can take the clipboard's image.
            .onPasteCommand(of: [.fileURL, .image], validator: { _ in onPaste }, perform: { $0() })
            .onDeleteCommand(perform: onDelete)
    }
}
