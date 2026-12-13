import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What counts as a source image (img2img input, Edit reference, template example),
/// in one place for the drop targets, paste and the open panels (HIG-W6-10, HIG-W6-22).
///
/// mflux reads PNG, JPEG and WebP as they are. Other image formats people have at
/// hand (HEIC from an iPhone or AirDrop, TIFF, GIF, BMP) are accepted too and
/// turned into a PNG first, the way a pasted image is.
nonisolated enum SourceImageFormat {
    /// File extensions mflux reads directly; these go through untouched.
    static let nativeExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    /// Every type a source-image picker or drop target takes.
    static let contentTypes: [UTType] = [.png, .jpeg, .webP, .heic, .heif, .tiff, .gif, .bmp]

    /// Whether the file's extension names one of ``contentTypes``.
    static func isAcceptable(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return contentTypes.contains { type.conforms(to: $0) }
    }

    /// A path mflux can read for the image at `path`: the file itself when it is
    /// PNG, JPEG or WebP; else a PNG copy written to `directory`, named
    /// `<tempPrefix>-<time>-<id>.png`. Nil when the file is not an acceptable
    /// image or ImageIO can't decode it. Throws when the copy can't be written.
    static func usablePath(
        for path: String, tempPrefix: String,
        directory: URL = FileManager.default.temporaryDirectory
    ) throws -> String? {
        let url = URL(fileURLWithPath: path)
        guard isAcceptable(url) else { return nil }
        if nativeExtensions.contains(url.pathExtension.lowercased()) {
            return path
        }
        // Drawn upright: an iPhone photo held sideways keeps its pixels rotated plus an
        // Orientation tag, which a reader may not apply.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let size = pixelSize(of: source),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: size,
              ] as CFDictionary) else { return nil }
        let out = directory.appendingPathComponent(
            "\(tempPrefix)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).png"
        )
        guard let destination = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: out.path]) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: out.path])
        }
        return out.path
    }

    /// The image's longer side in pixels, so the upright copy keeps its full size.
    private static func pixelSize(of source: CGImageSource) -> Int? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(width, height)
    }
}
