import AppKit
@testable import MLXBits_Image_Studio
import Testing

/// View ▸ Actual Size counts pixels, not points.
struct NSImagePixelSizeTests {
    @Test func aHighResolutionBitmapReportsItsPixels() throws {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        // Saved at 144 dpi: 100 × 50 points.
        rep.size = NSSize(width: 100, height: 50)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        #expect(image.size == CGSize(width: 100, height: 50))
        #expect(image.pixelSize == CGSize(width: 200, height: 100))
    }

    @Test func anImageWithoutABitmapFallsBackToItsSize() {
        #expect(NSImage(size: NSSize(width: 30, height: 20)).pixelSize == CGSize(width: 30, height: 20))
    }
}
