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
        let options = [kCGImageDestinationLossyCompressionQuality: lossyQuality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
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
