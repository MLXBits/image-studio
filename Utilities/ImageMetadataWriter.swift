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
        var sourceType: String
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
    static func clean(at path: String) -> Bool {
        clean(at: path, sidecarOf: path)
    }

    /// Writes the provenance `original` carries (its source type and creator
    /// tool) into `copy`, a fresh re-encode with no metadata of its own, for an
    /// image with no sidecar: no copy drops an AI tag. True, with the copy
    /// unchanged, when the original carries none.
    static func carryProvenance(from original: String, to copy: String) -> Bool {
        guard let tags = existingTags(at: original) else { return true }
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

    /// Puts `data` in place of the file's contents, keeping the file's extended
    /// attributes, permissions and dates. The new bytes go to a hidden sibling,
    /// take the file's metadata, then swap places with it in one step, so a
    /// reader never sees half a file. False when the file is gone by then: an
    /// image trashed meanwhile is not brought back.
    ///
    /// A volume that cannot swap (exFAT, FAT, most SMB shares) gets a plain
    /// rename over the file, once the file is seen to be still there. `swap`
    /// returns 0 or an `errno` code; tests pass one to force that path.
    static func replaceContents(
        of path: String, with data: Data,
        swap: (String, String) -> Int32 = { renamex_np($0, $1, UInt32(RENAME_SWAP)) == 0 ? 0 : errno }
    ) -> Bool {
        let url = URL(fileURLWithPath: path)
        let temp = url.deletingLastPathComponent()
            // Not named after the image: a name near the 255-byte limit would overflow.
            .appendingPathComponent(".metadata-\(UUID().uuidString)")
        // After a swap the sibling holds the old contents; after a rename, nothing.
        // It may have taken a locked file's flags, which would keep it.
        defer {
            _ = clearLock(at: temp.path)
            try? FileManager.default.removeItem(at: temp)
        }
        do {
            try data.write(to: temp, options: .withoutOverwriting)
        } catch {
            logger.warning("Could not write an image's new metadata: \(error.localizedDescription)")
            return false
        }
        // COPYFILE_STAT carries the modification date and mode; COPYFILE_METADATA
        // the extended attributes and ACL. It fails when the file is gone, and so
        // does the swap (ENOENT).
        guard copyfile(path, temp.path, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_STAT)) == 0 else {
            logger.warning("Left an image as it was: \(String(cString: strerror(errno)))")
            return false
        }
        // COPYFILE_STAT carries a locked file's flags too. A locked original
        // stays locked, and the swap below fails on it, as it should.
        guard clearLock(at: temp.path) else {
            logger.warning("Left an image as it was: \(String(cString: strerror(errno)))")
            return false
        }
        let swapError = swap(temp.path, path)
        if swapError == 0 {
            return true
        }
        guard swapError == ENOTSUP || swapError == EINVAL else {
            logger.warning("Left an image as it was: \(String(cString: strerror(swapError)))")
            return false
        }
        logger.debug("This volume cannot swap files; renaming the rewritten image over the original")
        // A rename would recreate a file trashed meanwhile, so check it first.
        guard FileManager.default.fileExists(atPath: path), rename(temp.path, path) == 0 else {
            logger.warning("Left an image as it was: it is gone, or could not be replaced")
            return false
        }
        return true
    }

    /// Removes ``privateAttributes`` from the file itself (not a link's target).
    /// An attribute that is not there is not a failure.
    static func removePrivateAttributes(at path: String) -> Bool {
        privateAttributes.allSatisfy { name in
            removexattr(path, name, XATTR_NOFOLLOW) == 0 || errno == ENOATTR
        }
    }

    private static func clean(at path: String, sidecarOf source: String) -> Bool {
        let tags = sidecarBlock(of: source, includeSettings: false)
            .map { Tags(sourceType: $0.sourceType.uri, creatorTool: $0.creatorTool) }
            ?? existingTags(at: path)
        return rewrite(at: path, tags: tags, keepComfy: false)
    }

    private static func sidecarBlock(of image: String, includeSettings: Bool) -> EmbeddedMetadata? {
        guard let data = try? Data(contentsOf: MetadataSidecar.sidecarURL(for: image)) else { return nil }
        return EmbeddedMetadata.fromSidecar(
            data, includeSettings: includeSettings, creatorTool: EmbeddedMetadata.appCreatorTool
        )
    }

    /// The provenance the file already carries: its source type, and its creator
    /// tool if it has one.
    private static func existingTags(at path: String) -> Tags? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let type = CGImageMetadataCopyStringValueWithPath(metadata, nil, sourceTypePath as CFString) as String?,
              !type.isEmpty else { return nil }
        let tool = CGImageMetadataCopyStringValueWithPath(metadata, nil, creatorToolPath as CFString) as String?
        return Tags(sourceType: type, creatorTool: tool)
    }

    /// Strips the file's metadata and writes `tags` (nil: nothing) in its place,
    /// under ``ImageFileLock`` from the read to the swap. With `fileNumber`, only
    /// if the file at `path` is still that one.
    private static func rewrite(at path: String, tags: Tags?, keepComfy: Bool, onlyIfFile fileNumber: Int? = nil) -> Bool {
        ImageFileLock.withLock(path: path) {
            if let fileNumber, GalleryTrash.fileNumber(of: path) != fileNumber {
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
            guard rewritten != data else { return true }
            return replaceContents(of: path, with: rewritten)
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
        let orientation = CGImageSourceCreateWithData(data as CFData, nil).flatMap { orientation(of: $0) }
        if let exif = PNGChunks.exifChunk(userComment: tags?.userComment, orientation: orientation) {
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
        let orientation = orientation(of: source)
        func withOrientation(_ metadata: CGMutableImageMetadata) -> CGMutableImageMetadata {
            if let orientation {
                CGImageMetadataSetValueWithPath(metadata, nil, "tiff:Orientation" as CFString, "\(orientation)" as CFString)
            }
            return metadata
        }

        guard var out = copied(source, metadata: withOrientation(CGImageMetadataCreateMutable()), excludingXMP: true)
        else { return nil }
        var written = tags
        if var tags {
            // ImageIO stores UserComment as ASCII and turns anything else into `?`.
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
            Double(text) == nil && !ours.contains { $0.contains(text) }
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
        var properties = ["<Iptc4xmpExt:DigitalSourceType>\(escaped(tags.sourceType))</Iptc4xmpExt:DigitalSourceType>"]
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

    /// The JSON `text` with every non-ASCII character written as a `\uXXXX`
    /// escape (a surrogate pair above U+FFFF): the same JSON value, in ASCII.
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
