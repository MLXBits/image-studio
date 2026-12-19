import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The metadata panel's "Time" row, shared by every family's sidecar and job.
@MainActor
struct ImageMetadataInfoTests {
    private let start = Date(timeIntervalSince1970: 1000)

    private let english = Locale(identifier: "en_US")

    /// Built by the system's duration format, so it follows the locale (HIG-W8-17).
    @Test func elapsedUsesDurationUnits() {
        #expect(ImageMetadataInfo.elapsed(from: start, to: start.addingTimeInterval(65), locale: english) == "1m 5s")
        #expect(ImageMetadataInfo.elapsed(from: start, to: start.addingTimeInterval(45), locale: english) == "45s")
        #expect(ImageMetadataInfo.elapsed(from: start, to: start.addingTimeInterval(9.9), locale: english) == "9s")
        #expect(ImageMetadataInfo.elapsed(from: start, to: nil, locale: english) == nil)
    }
}
