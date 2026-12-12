import AppKit
import SwiftUI

/// A reference thumbnail's larger preview. It opens on a click (or Space), not
/// on hover: a popover appears when asked for, and never covers the panel as
/// the pointer passes (HIG-W4-21). The image is read off the main thread.
struct ThumbnailPreview: ViewModifier {
    /// `size` scaled to fit within `limit` points on its longer side, keeping
    /// its aspect ratio. A smaller image keeps its own size.
    nonisolated static func fittedSize(_ size: CGSize, limit: CGFloat = 360) -> CGSize {
        let longer = max(size.width, size.height)
        guard longer > 0 else { return .zero }
        let scale = min(1, limit / longer)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    let imagePath: String

    @State private var isShowing = false
    @State private var image: NSImage?
    /// The path `image` was read from: the popover opens only once it matches.
    @State private var loadedPath: String?
    /// The image clicked before its read finished: the popover opens when that
    /// read does, and not for another image that has taken its place.
    @State private var showWhenLoaded: String?

    func body(content: Content) -> some View {
        // Read here, in the body, and passed into the popover as a value: read only
        // inside the popover's closure, a finished load never refreshes it, and the
        // popover opens with what it captured before the image arrived.
        let loaded = loadedPath == imagePath ? image : nil
        return Button {
            if loadedPath == imagePath {
                isShowing.toggle()
            } else {
                showWhenLoaded = imagePath
            }
        } label: { content }
            .buttonStyle(.plain)
            .help("Click to see the image larger")
            .accessibilityLabel("Preview \(URL(fileURLWithPath: imagePath).lastPathComponent)")
            .accessibilityHint("Shows the image larger")
            // Read as soon as the thumbnail shows, not when the popover opens: a
            // macOS popover keeps the size it opened at, so it must open around
            // the finished image, never around a placeholder.
            .task(id: imagePath) {
                // A new image closes the old one's popover, which would otherwise
                // stay up showing the can't-be-opened note until the new read ends.
                isShowing = false
                showWhenLoaded = nil
                let path = imagePath
                let read = await Task.detached(priority: .userInitiated) { NSImage(contentsOfFile: path) }.value
                guard !Task.isCancelled else { return }
                image = read
                loadedPath = path
                if showWhenLoaded == path {
                    isShowing = true
                }
                showWhenLoaded = nil
            }
            .popover(isPresented: $isShowing, arrowEdge: .trailing) {
                ThumbnailPreviewContent(image: loaded)
            }
    }
}

/// The popover's content: the image at its fitted size, or a note that it
/// can't be read.
private struct ThumbnailPreviewContent: View {
    let image: NSImage?

    var body: some View {
        Group {
            if let image, image.size.width > 0 {
                let size = ThumbnailPreview.fittedSize(image.size)
                Image(nsImage: image)
                    .resizable()
                    .frame(width: size.width, height: size.height)
                    .accessibilityHidden(true)
            } else {
                Text("The image can't be opened.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
    }
}
