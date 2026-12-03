import AppKit

extension NSImage {
    /// The size in pixels, which View ▸ Actual Size shows one to a point.
    /// `size` is in points, and differs for a file saved at other than 72 dpi.
    /// The largest bitmap's; `size` for an image with no bitmap (a PDF).
    var pixelSize: CGSize {
        let bitmaps = representations
            .map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
            .filter { $0.width > 0 && $0.height > 0 }
        return bitmaps.max { $0.width * $0.height < $1.width * $1.height } ?? size
    }
}
