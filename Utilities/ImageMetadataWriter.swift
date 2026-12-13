import Foundation
import ImageIO
import os

/// Writes the app's metadata block (``EmbeddedMetadata``) into image files, and
/// cleans them. PNGs are edited chunk by chunk (``PNGChunks``), so the pixels are
/// copied byte for byte. Other formats go through ImageIO's
/// `CGImageDestinationCopyImageSource`, which does not recompress.
///
/// The block is an XMP packet (`Iptc4xmpExt:DigitalSourceType`, `xmp:CreatorTool`
/// and, with settings, `exif:UserComment`) plus, with settings, the EXIF
/// UserComment. Every write swaps the new contents in atomically and keeps the
/// file itself: its extended attributes (cull flag, rating, Finder tags), its
/// permissions and its modification date.
nonisolated enum ImageMetadataWriter {
    /// Everything a write leaves in the file besides the pixels.
    nonisolated private struct Tags {
        /// Nil only for a copy's own tags carried with settings: a comment with no source type.
        var sourceType: String?
        var creatorTool: String?
        var userComment: String?
    }

    private static let logger = Logger(subsystem: "com.mlxbits.image-studio", category: "ImageMetadataWriter")
    private static let sourceTypePath = "Iptc4xmpExt:DigitalSourceType"
    private static let creatorToolPath = "xmp:CreatorTool"
    /// The text chunks ComfyUI writes its graph to.
    private static let comfyKeywords: Set = ["prompt", "workflow"]
    /// The extended attributes a copy for other apps sheds: the cull flag and
    /// rating, and Finder tags. The system's own (quarantine, provenance) stay.
    private static let privateAttributes = [
        GalleryCulling.flagAttr, GalleryCulling.ratingAttr, "com.apple.metadata:_kMDItemUserTags",
    ]

    /// Replaces every metadata block in the file (an earlier app block, mflux's
    /// EXIF, XMP, IPTC, any PNG text or `eXIf` chunk) with `block`. ComfyUI's
    /// `prompt` and `workflow` chunks are kept when `block` carries settings, and
    /// removed when it carries provenance only. False when the file is missing,
    /// unreadable, or not a whole image; the file is then unchanged.
    ///
    /// With `fileNumber`, the write happens only if the file at `path` is still
    /// that one (its inode): a run's image is embedded after it lands, and
    /// Remove Prompt and Settings, done in the meantime, puts a new file there.
    static func embed(_ block: EmbeddedMetadata, at path: String, onlyIfFile fileNumber: Int? = nil) -> Bool {
        let tags = Tags(
            sourceType: block.sourceType.uri, creatorTool: block.creatorTool, userComment: block.userComment
        )
        return rewrite(at: path, tags: tags, keepComfy: block.userComment != nil, onlyIfFile: fileNumber)
    }

    /// Removes every metadata block, ComfyUI's included, then writes provenance
    /// back only when the image has a sidecar (its source type comes from there)
    /// or the file already carried a source type (kept as it was). A photo with
    /// neither gains no tag.
    ///
    /// With `newFile`, the cleaned image is always a new file (inode), even when
    /// it was clean already, so an embed of the landed image still pending
    /// (``embed(_:at:onlyIfFile:)``) finds another file there and leaves it alone.
    static func clean(at path: String, newFile: Bool = false) -> Bool {
        clean(at: path, sidecarOf: path, newFile: newFile)
    }

    /// Writes the provenance `original` carries (its source type and creator
    /// tool) into `copy`, a fresh re-encode with no metadata of its own, for an
    /// image with no sidecar: no copy drops an AI tag. With `includeSettings`,
    /// the original's EXIF UserComment goes too, as a plain copy of it keeps it.
    /// True, with the copy unchanged, when the original carries none.
    static func carryProvenance(from original: String, to copy: String, includeSettings: Bool = false) -> Bool {
        guard let tags = existingTags(at: original, withComment: includeSettings) else { return true }
        return rewrite(at: copy, tags: tags, keepComfy: false)
    }

    /// The file's `Iptc4xmpExt:DigitalSourceType` URI, as written: it may be a
    /// value this app never writes. Nil when the file has none.
    static func existingSourceType(at path: String) -> String? {
        existingTags(at: path)?.sourceType
    }

    /// Copies the file to `destination`, which must not exist, then cleans the
    /// copy, taking provenance from the original's sidecar, and removes the cull
    /// flag, rating and Finder tags from it: the copy is for other apps. On
    /// failure nothing is left at `destination`.
    static func cleanCopy(of path: String, to destination: URL) -> Bool {
        guard unlockedCopy(of: path, to: destination) else { return false }
        guard clean(at: destination.path, sidecarOf: path), removePrivateAttributes(at: destination.path) else {
            try? FileManager.default.removeItem(at: destination)
            return false
        }
        return true
    }

    /// Copies the file to `destination`, which must not exist, without the
    /// original's lock: a copy of a locked image would be locked too, so it
    /// could be neither rewritten nor removed. A symbolic link is followed: the
    /// copy is the image, not a link that may not resolve where it lands. False,
    /// with nothing left at `destination`, when the copy fails.
    static func unlockedCopy(of path: String, to destination: URL) -> Bool {
        do {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path).resolvingSymlinksInPath(), to: destination)
        } catch {
            logger.warning("Could not copy an image: \(error.localizedDescription)")
            return false
        }
        guard clearLock(at: destination.path) else {
            logger.warning("Could not unlock a copied image: \(String(cString: strerror(errno)))")
            try? FileManager.default.removeItem(at: destination)
            return false
        }
        return true
    }

    /// Clears the user and system immutable and append-only flags (Finder's
    /// Locked is `uchg`) on the file itself, not a link's target. Only for a
    /// file this app just made: never the user's own.
    static func clearLock(at path: String) -> Bool {
        let lockFlags = UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND)
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        guard info.st_flags & lockFlags != 0 else { return true }
        return lchflags(path, info.st_flags & ~lockFlags) == 0
    }

    /// Embeds the block built from the sidecar beside `source` (default: `path`)
    /// into `path`. False, with the file unchanged, when there is no readable
    /// sidecar. `fileNumber` as in ``embed(_:at:onlyIfFile:)``.
    static func embedFromSidecar(
        at path: String, sidecarOf source: String? = nil, includeSettings: Bool, onlyIfFile fileNumber: Int? = nil
    ) -> Bool {
        guard let block = sidecarBlock(of: source ?? path, includeSettings: includeSettings) else {
            logger.warning("Left an image as it was: no readable sidecar to embed")
            return false
        }
        return embed(block, at: path, onlyIfFile: fileNumber)
    }

    /// Removes ``privateAttributes`` from the file itself (not a link's target).
    /// An attribute that is not there is not a failure.
    static func removePrivateAttributes(at path: String) -> Bool {
        privateAttributes.allSatisfy { name in
            removexattr(path, name, XATTR_NOFOLLOW) == 0 || errno == ENOATTR
        }
    }

    private static func clean(at path: String, sidecarOf source: String, newFile: Bool = false) -> Bool {
        let tags = sidecarBlock(of: source, includeSettings: false)
            .map { Tags(sourceType: $0.sourceType.uri, creatorTool: $0.creatorTool) }
            ?? existingTags(at: path)
        return rewrite(at: path, tags: tags, keepComfy: false, newFile: newFile)
    }

    private static func sidecarBlock(of image: String, includeSettings: Bool) -> EmbeddedMetadata? {
        guard let data = try? Data(contentsOf: MetadataSidecar.sidecarURL(for: image)) else { return nil }
        return EmbeddedMetadata.fromSidecar(
            data, includeSettings: includeSettings, creatorTool: EmbeddedMetadata.appCreatorTool
        )
    }

    /// The provenance the file already carries: its source type, and its creator
    /// tool if it has one. With `withComment`, its EXIF UserComment too, and then
    /// a comment alone is enough; otherwise nil when it has no source type.
    private static func existingTags(at path: String, withComment: Bool = false) -> Tags? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        func value(_ key: String) -> String? {
            metadata.flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, key as CFString) as String? }
                .flatMap { $0.isEmpty ? nil : $0 }
        }
        let type = value(sourceTypePath)
        let comment = withComment ? existingComment(of: source) ?? value("exif:UserComment") : nil
        guard type != nil || comment != nil else { return nil }
        return Tags(sourceType: type, creatorTool: value(creatorToolPath), userComment: comment)
    }

    /// The image's EXIF UserComment, or nil when it has none.
    private static func existingComment(of source: CGImageSource) -> String? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        return (exif?[kCGImagePropertyExifUserComment] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Strips the file's metadata and writes `tags` (nil: nothing) in its place,
    /// under ``ImageFileLock`` from the read to the swap. With `fileNumber`, only
    /// if the file at `path` is still that one. With `newFile`, the result is a new
    /// file even when nothing changed (see ``clean(at:newFile:)``).
    private static func rewrite(
        at path: String, tags: Tags?, keepComfy: Bool, onlyIfFile fileNumber: Int? = nil, newFile: Bool = false
    ) -> Bool {
        ImageFileLock.withLock(path: path) {
            guard let current = GalleryTrash.fileNumber(of: path) else {
                logger.warning("Left an image as it was: it is gone")
                return false
            }
            if let fileNumber, current != fileNumber {
                logger.debug("Left an image as it was: another file has taken its place")
                return false
            }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                logger.warning("Left an image as it was: could not read it")
                return false
            }
            let rewritten = PNGChunks.isPNG(data)
                ? rewrittenPNG(data, tags: tags, keepComfy: keepComfy)
                : rewrittenViaImageIO(data, tags: tags)
            guard let rewritten else {
                logger.warning("Left an image's metadata as it was: not a whole image ImageIO can rewrite")
                return false
            }
            guard rewritten != data || newFile else { return true }
            return replaceContents(of: path, with: rewritten, expecting: current)
        }
    }

    /// The PNG with every text and `eXIf` chunk removed (ComfyUI's kept when
    /// `keepComfy`) and the block's chunks placed before the pixels. The
    /// image's orientation, which lives in the `eXIf` chunk, is written back.
    /// Nil when the file is not a whole PNG.
    private static func rewrittenPNG(_ data: Data, tags: Tags?, keepComfy: Bool) -> Data? {
        guard let chunks = PNGChunks.parse(data) else { return nil }
        let kept = chunks.filter { chunk in
            !PNGChunks.metadataTypes.contains(chunk.type)
                || keepComfy && chunk.keyword.map { comfyKeywords.contains($0) } == true
        }
        var added: [PNGChunks.Chunk] = []
        let rotation = CGImageSourceCreateWithData(data as CFData, nil).flatMap { orientation(of: $0) }
        if let exif = PNGChunks.exifChunk(userComment: tags?.userComment, orientation: rotation) {
            added.append(exif)
        }
        if let tags {
            added.append(PNGChunks.xmpChunk(xmpPacket(tags)))
        }
        return PNGChunks.assemble(PNGChunks.inserting(added, into: kept))
    }

    /// The image's EXIF orientation, or nil when it is the default (1) or unset.
    private static func orientation(of source: CGImageSource) -> Int? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (properties?[kCGImagePropertyOrientation] as? Int).flatMap { $0 == 1 ? nil : $0 }
    }

    /// The image re-emitted with only `tags` (and its orientation) as metadata,
    /// in two passes: everything out, then the block in. One pass that adds XMP
    /// carries a JPEG's IPTC block through. ImageIO writes `exif:UserComment` to
    /// the EXIF block as well as to XMP. Nil when any of the original's metadata
    /// text is left in the result (see ``keepsForeignText``).
    private static func rewrittenViaImageIO(_ data: Data, tags: Tags?) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Replacing the metadata drops the orientation tag too, which would turn
        // a camera photo on its side.
        let rotation = orientation(of: source)
        func withOrientation(_ metadata: CGMutableImageMetadata) -> CGMutableImageMetadata {
            if let rotation {
                CGImageMetadataSetValueWithPath(metadata, nil, "tiff:Orientation" as CFString, "\(rotation)" as CFString)
            }
            return metadata
        }

        guard var out = copied(source, metadata: withOrientation(CGImageMetadataCreateMutable()), excludingXMP: true)
        else { return nil }
        var written = tags
        if var tags {
            // ImageIO stores UserComment as ASCII, in the EXIF block and its XMP copy alike, and
            // turns anything else into `?`. Escaped, a JSON comment keeps its value, and other text
            // carried from another image keeps what it says; ASCII text is left as it is.
            tags.userComment = tags.userComment.map { asciiEscaped($0) }
            written = tags
            guard let parsed = CGImageMetadataCreateFromXMPData(Data(xmpPacket(tags).utf8) as CFData),
                  let metadata = CGImageMetadataCreateMutableCopy(parsed),
                  let bare = CGImageSourceCreateWithData(out as CFData, nil),
                  let tagged = copied(bare, metadata: withOrientation(metadata), excludingXMP: false)
            else { return nil }
            out = tagged
        }
        guard !keepsForeignText(of: source, in: out, besides: written) else {
            logger.warning("Left an image as it was: ImageIO cannot remove all of this format's metadata")
            return nil
        }
        return out
    }

    /// `source` copied without recompression, with `metadata` in place of its own.
    private static func copied(_ source: CGImageSource, metadata: CGImageMetadata, excludingXMP: Bool) -> Data? {
        guard let type = CGImageSourceGetType(source) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type, CGImageSourceGetCount(source), nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeXMP: excludingXMP,
            kCGImageMetadataShouldExcludeGPS: true,
        ]
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else { return nil }
        return out as Data
    }

    /// Whether `output` still holds text from the original's metadata that
    /// `tags` did not put there. ImageIO cannot take every block out of every
    /// format: a HEIC keeps its EXIF, and a TIFF keeps the old bytes, unreferenced.
    /// So the result's metadata is read back, and its bytes searched for any
    /// longer original string (a prompt, a caption), as stored or XML-escaped.
    private static func keepsForeignText(of original: CGImageSource, in output: Data, besides tags: Tags?) -> Bool {
        let ours = [tags?.sourceType, tags?.creatorTool, tags?.userComment].compactMap(\.self)
        let foreign = metadataStrings(of: original).filter { text in
            // A short number is a value the copy carries itself (a pixel size, the
            // orientation); a longer one may be a comment, and is looked for.
            (Double(text) == nil || text.utf8.count >= 8) && !ours.contains { $0.contains(text) }
        }
        guard !foreign.isEmpty else { return false }
        guard let result = CGImageSourceCreateWithData(output as CFData, nil) else { return true }
        if !foreign.isDisjoint(with: metadataStrings(of: result)) {
            return true
        }
        return foreign.contains { text in
            text.utf8.count >= 8
                && (output.range(of: Data(text.utf8)) != nil || output.range(of: Data(escaped(text).utf8)) != nil)
        }
    }

    /// Every non-empty string in each image's property dictionaries (EXIF,
    /// IPTC, GPS, TIFF and the rest) and XMP tags, at any depth, but ImageIO's own:
    /// a multi-page TIFF can hold text on any page.
    private static func metadataStrings(of source: CGImageSource) -> Set<String> {
        var strings = Set<String>()
        func collect(_ value: Any) {
            switch value {
            case let text as String where !text.isEmpty: strings.insert(text)
            case let dict as [AnyHashable: Any]: dict.values.forEach { collect($0) }
            case let array as [Any]: array.forEach { collect($0) }
            default: break
            }
        }
        for index in 0 ..< CGImageSourceGetCount(source) {
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] {
                properties.values.filter { $0 is [AnyHashable: Any] }.forEach { collect($0) }
            }
            guard let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil) else { continue }
            let options = [kCGImageMetadataEnumerateRecursively: true] as CFDictionary
            CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, options) { path, tag in
                // `iio:` is ImageIO's own bookkeeping (`iio:hasXMP`), not the file's.
                if !(path as String).hasPrefix("iio:"), let value = CGImageMetadataTagCopyValue(tag) {
                    collect(value)
                }
                return true
            }
        }
        return strings
    }

    /// The XMP packet for `tags`. UserComment is a language alternative, as the
    /// EXIF-in-XMP schema defines it.
    private static func xmpPacket(_ tags: Tags) -> String {
        var properties: [String] = []
        if let type = tags.sourceType {
            properties.append("<Iptc4xmpExt:DigitalSourceType>\(escaped(type))</Iptc4xmpExt:DigitalSourceType>")
        }
        if let tool = tags.creatorTool {
            properties.append("<xmp:CreatorTool>\(escaped(tool))</xmp:CreatorTool>")
        }
        if let comment = tags.userComment {
            properties.append(
                #"<exif:UserComment><rdf:Alt><rdf:li xml:lang="x-default">"#
                    + escaped(comment) + "</rdf:li></rdf:Alt></exif:UserComment>"
            )
        }
        return """
        <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:Iptc4xmpExt="http://iptc.org/std/Iptc4xmpExt/2008-02-29/"
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:exif="http://ns.adobe.com/exif/1.0/">
           \(properties.joined(separator: "\n   "))
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """
    }

    /// `text` with every non-ASCII character written as a `\uXXXX` escape (a
    /// surrogate pair above U+FFFF): for JSON, the same value, in ASCII.
    private static func asciiEscaped(_ text: String) -> String {
        text.utf16.reduce(into: "") { out, unit in
            out += unit < 0x80 ? String(UnicodeScalar(UInt8(unit))) : String(format: "\\u%04x", unit)
        }
    }

    /// `text` as XML character data: markup characters escaped, and every
    /// character outside XML 1.0's `Char` production (C0 controls but tab, line
    /// feed and return; U+FFFE and U+FFFF) dropped.
    private static func escaped(_ text: String) -> String {
        let allowed = String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x9, 0xA, 0xD, 0x20 ... 0xD7FF, 0xE000 ... 0xFFFD, 0x10000 ... 0x10FFFF: true
            default: false
            }
        }))
        return allowed
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
