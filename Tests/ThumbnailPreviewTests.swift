import CoreGraphics
@testable import MLXBits_Image_Studio
import Testing

struct ThumbnailPreviewTests {
    @Test func aLargeImageFitsWithinTheLimitKeepingItsShape() {
        #expect(ThumbnailPreview.fittedSize(CGSize(width: 1024, height: 768)) == CGSize(width: 360, height: 270))
        let tall = ThumbnailPreview.fittedSize(CGSize(width: 768, height: 1344))
        #expect(tall.height == 360)
        #expect(abs(tall.width - 205.714) < 0.001)
    }

    @Test func aSmallImageKeepsItsOwnSize() {
        #expect(ThumbnailPreview.fittedSize(CGSize(width: 200, height: 100)) == CGSize(width: 200, height: 100))
    }

    @Test func anEmptySizeIsZero() {
        #expect(ThumbnailPreview.fittedSize(.zero) == .zero)
    }
}
