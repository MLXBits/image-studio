import Foundation

// MARK: - Metadata stripping

/// Removes the prompt, the settings and every other metadata block from an image
/// in place, keeping its provenance tag (``ImageMetadataWriter/clean(at:)``), its
/// modification date and its cull flag and rating. Returns `true` on success.
nonisolated func stripImageMetadata(atPath path: String) -> Bool {
    // The clean rewrites the file atomically, which drops extended attributes.
    // Capture the cull flag/rating first and re-apply after so a sanitized copy
    // keeps its pick/reject verdict and stars.
    let flag = GalleryCulling.readFlag(path: path)
    let rating = GalleryCulling.readRating(path: path)

    guard ImageMetadataWriter.clean(at: path) else { return false }
    GalleryCulling.writeFlag(flag, path: path)
    GalleryCulling.writeRating(rating, path: path)
    return true
}
