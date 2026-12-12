import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing

/// Image fixtures and readers shared by the metadata, export and hand-off tests.
enum TestImages {
    /// The block most fixtures embed: a prompt, with text-to-image provenance.
    static let foxBlock = EmbeddedMetadata(
        userComment: #"{"prompt":"a fox"}"#, sourceType: .trainedAlgorithmicMedia, creatorTool: "T 1"
    )

    /// A blank RGBA bitmap.
    static func bitmap(width: Int = 4, height: Int = 4) throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
    }

    /// A blank 4×4 image in `format`, written to `root/name`; the folder is
    /// made first. Returns the file's path.
    static func write(_ name: String, in root: URL, _ format: NSBitmapImageRep.FileType = .png) throws -> String {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name)
        try #require(bitmap().representation(using: format, properties: [:])).write(to: url)
        return url.path
    }

    /// `rep` written to `url` as `type` (a UTType identifier) with `properties`
    /// as its metadata; the folder is made first.
    static func write(
        _ rep: NSBitmapImageRep, to url: URL, type: String, properties: [CFString: Any]
    ) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = try #require(rep.cgImage)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// The file's EXIF UserComment, as ImageIO reads it.
    static func userComment(_ path: String) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return nil }
        return exif[kCGImagePropertyExifUserComment] as? String
    }

    /// The file's XMP value at `key` (a prefixed path such as `xmp:CreatorTool`).
    static func xmpValue(_ path: String, _ key: String) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return nil }
        return CGImageMetadataCopyStringValueWithPath(metadata, nil, key as CFString) as String?
    }
}
