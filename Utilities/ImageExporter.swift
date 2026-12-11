import Foundation
import ImageIO
import os

/// Writes one image to a chosen place in a chosen format, with or without the
/// prompt and settings. Fails closed: a file that may carry the prompt when the
/// box is clear is removed, never kept.
nonisolated enum ImageExporter {
    private static let logger = Logger(subsystem: "com.mlxbits.image-studio", category: "ImageExporter")
    private static let lossyQuality = 0.9

    /// True when `url` now holds the image. An existing `url` is never replaced;
    /// the caller picks a fresh name. On failure nothing is left at `url`.
    static func export(_ path: String, to url: URL, format: ExportFormat, includeSettings: Bool) -> Bool {
        guard !FileManager.default.fileExists(atPath: url.path) else {
            logger.warning("Did not export over an existing file")
            return false
        }
        let done = switch format {
        case .png: exportPNG(path, to: url, includeSettings: includeSettings)
        case .jpeg, .heic: exportReencoded(path, to: url, format: format, includeSettings: includeSettings)
        }
        if !done {
            try? FileManager.default.removeItem(at: url)
        }
        return done
    }

    private static func exportPNG(_ path: String, to url: URL, includeSettings: Bool) -> Bool {
        guard includeSettings else {
            return ImageMetadataWriter.cleanCopy(of: path, to: url)
        }
        do {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: url)
        } catch {
            logger.warning("Could not copy an image to export: \(error.localizedDescription)")
            return false
        }
        // The copy is for other apps: no cull flag, rating or Finder tags.
        guard ImageMetadataWriter.removePrivateAttributes(at: url.path) else { return false }
        // An image with no sidecar has no block of ours to write: a plain copy.
        guard FileManager.default.fileExists(atPath: MetadataSidecar.sidecarURL(for: path).path) else { return true }
        return ImageMetadataWriter.embedFromSidecar(at: url.path, sidecarOf: path, includeSettings: true)
    }

    private static func exportReencoded(
        _ path: String, to url: URL, format: ExportFormat, includeSettings: Bool
    ) -> Bool {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithURL(
                  url as CFURL, format.utType.identifier as CFString, 1, nil
              ) else {
            logger.warning("Could not read an image to export")
            return false
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: lossyQuality]
        // The decoded pixels are unrotated: keep the source's orientation.
        if let orientation = props?[kCGImagePropertyOrientation] {
            options[kCGImagePropertyOrientation] = orientation
        }
        // JPEG has no alpha: transparent pixels become white, not black.
        let flattened = format == .jpeg ? (onWhite(image) ?? image) : image
        CGImageDestinationAddImage(destination, flattened, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return false }
        // The re-encode carries no source metadata; now the block, or provenance only.
        if includeSettings, FileManager.default.fileExists(atPath: MetadataSidecar.sidecarURL(for: path).path) {
            return ImageMetadataWriter.embedFromSidecar(at: url.path, sidecarOf: path, includeSettings: true)
        }
        if includeSettings {
            return true
        }
        return cleanReencoded(at: url.path, sidecarOf: path)
    }

    /// `image` drawn over white, or nil when it has no alpha or can't be drawn.
    private static func onWhite(_ image: CGImage) -> CGImage? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return nil
        default: break
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// True when `url` is one of the `sources`: an export must never be written
    /// over an image it is exporting. Compared as resolved paths.
    static func isSource(_ url: URL, among sources: [String]) -> Bool {
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        return sources.contains { URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path == target }
    }

    /// As ``export(_:to:format:includeSettings:)``, but `url` may exist (the
    /// save panel asked about replacing it): the export goes to a hidden sibling
    /// first, then swaps in, so a failure leaves the old file as it was.
    static func exportReplacing(_ path: String, to url: URL, format: ExportFormat, includeSettings: Bool) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return export(path, to: url, format: format, includeSettings: includeSettings)
        }
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).\(format.fileExtension)")
        defer { try? fm.removeItem(at: temp) }
        guard export(path, to: temp, format: format, includeSettings: includeSettings) else { return false }
        return (try? fm.replaceItemAt(url, withItemAt: temp)) != nil
    }

    /// Provenance for a re-encoded copy: from the original's sidecar. The
    /// writer's `clean` reads the sidecar beside the file it cleans, so a copy
    /// uses the sidecar-aware embed with settings off.
    private static func cleanReencoded(at copy: String, sidecarOf original: String) -> Bool {
        if FileManager.default.fileExists(atPath: MetadataSidecar.sidecarURL(for: original).path) {
            return ImageMetadataWriter.embedFromSidecar(at: copy, sidecarOf: original, includeSettings: false)
        }
        return ImageMetadataWriter.clean(at: copy)
    }
}
