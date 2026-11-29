import Foundation
import ImageIO
@testable import MLXBits_Image_Studio
import Testing

/// A FLUX 3 edit takes its first reference's size, so the panel hides its size picker and the info panel reads
/// the image's real size instead of the form's.
struct Flux3EditSizeTests {
    private static func png(width: Int, height: Int) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flux3-size-\(UUID().uuidString).png")
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url.path
    }

    @Test func onlyAFlux3EditHidesTheSizePicker() {
        let form = ParamsPanelState()
        form.model = .flux3Klein
        #expect(form.showsSizePicker)
        form.isEditMode = true
        #expect(!form.showsSizePicker)
        form.model = .flux2Klein4B
        #expect(form.showsSizePicker)
        form.model = .custom
        form.customBaseModel = .flux3KleinBase
        #expect(!form.showsSizePicker)
    }

    @Test func theInfoPanelShowsAFlux3EditsRealSize() throws {
        let output = try Self.png(width: 64, height: 32)
        let job = FluxJob(
            model: .flux3Klein, prompt: "x", width: 1024, height: 1024, isEditMode: true, editImagePaths: ["/ref.png"]
        )
        let info = ImageMetadataInfo(flux: GenerationMetadata.from(job: job), path: output)
        #expect(info.width == 64 && info.height == 32)
    }

    @Test func otherFluxImagesKeepTheirRecordedSize() throws {
        let output = try Self.png(width: 64, height: 32)
        let edit = FluxJob(
            model: .flux2Klein4B, prompt: "x", width: 1024, height: 768, isEditMode: true, editImagePaths: ["/ref.png"]
        )
        let info = ImageMetadataInfo(flux: GenerationMetadata.from(job: edit), path: output)
        #expect(info.width == 1024 && info.height == 768)
    }
}
