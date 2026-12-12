import Foundation

// MARK: - Metadata stripping

/// Removes the prompt, the settings and every other metadata block from an image
/// in place, keeping its provenance tag (``ImageMetadataWriter/clean(at:)``). The
/// file keeps its modification date, cull flag and rating: the writer swaps the
/// contents and keeps the file. Returns `true` on success. The result is always a
/// new file, so a run's embed still pending for the image can't write the
/// settings back into it.
nonisolated func stripImageMetadata(atPath path: String) -> Bool {
    ImageMetadataWriter.clean(at: path, newFile: true)
}
