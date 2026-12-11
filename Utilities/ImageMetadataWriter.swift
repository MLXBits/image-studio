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
/// UserComment. Every write replaces the file atomically and keeps its
/// modification date. Extended attributes do not survive the replace.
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

    /// Replaces every metadata block in the file (an earlier app block, mflux's
    /// EXIF, XMP, IPTC, any PNG text or `eXIf` chunk) with `block`. ComfyUI's
    /// `prompt` and `workflow` chunks are kept when `block` carries settings, and
    /// removed when it carries provenance only. False when the file is missing,
    /// unreadable, or not a whole image; the file is then unchanged.
    static func embed(_ block: EmbeddedMetadata, at path: String) -> Bool {
        let tags = Tags(
            sourceType: block.sourceType.uri, creatorTool: block.creatorTool, userComment: block.userComment
        )
        return rewrite(at: path, tags: tags, keepComfy: block.userComment != nil)
    }

    /// Removes every metadata block, ComfyUI's included, then writes provenance
    /// back only when the image has a sidecar (its source type comes from there)
    /// or the file already carried a source type (kept as it was). A photo with
    /// neither gains no tag.
    static func clean(at path: String) -> Bool {
        clean(at: path, sidecarOf: path)
    }

    /// The file's `Iptc4xmpExt:DigitalSourceType` URI, as written: it may be a
    /// value this app never writes. Nil when the file has none.
    static func existingSourceType(at path: String) -> String? {
        existingTags(at: path)?.sourceType
    }

    /// Copies the file to `destination`, which must not exist, then cleans the
    /// copy, taking provenance from the original's sidecar, and removes every
    /// extended attribute from it (cull flag, rating, quarantine): the copy is
    /// for other apps. On failure nothing is left at `destination`.
    static func cleanCopy(of path: String, to destination: URL) -> Bool {
        do {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: destination)
        } catch {
            logger.warning("Could not copy an image to clean: \(error.localizedDescription)")
            return false
        }
        guard clean(at: destination.path, sidecarOf: path), removeExtendedAttributes(at: destination.path) else {
            try? FileManager.default.removeItem(at: destination)
            return false
        }
        return true
    }

    /// Embeds the block built from the sidecar beside `source` (default: `path`)
    /// into `path`. False, with the file unchanged, when there is no readable
    /// sidecar.
    static func embedFromSidecar(at path: String, sidecarOf source: String? = nil, includeSettings: Bool) -> Bool {
        guard let block = sidecarBlock(of: source ?? path, includeSettings: includeSettings) else { return false }
        return embed(block, at: path)
    }

    /// Removes every extended attribute from the file itself (not a link's target).
    private static func removeExtendedAttributes(at path: String) -> Bool {
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return size == 0 }
        var names = [CChar](repeating: 0, count: size)
        let read = listxattr(path, &names, size, XATTR_NOFOLLOW)
        guard read >= 0 else { return false }
        // NUL-separated names.
        for name in names.prefix(read).split(separator: 0) {
            let removed = Array(name + [0]).withUnsafeBufferPointer { removexattr(path, $0.baseAddress, XATTR_NOFOLLOW) }
            guard removed == 0 else {
                logger.warning("Could not remove an extended attribute from a clean copy")
                return false
            }
        }
        return listxattr(path, nil, 0, XATTR_NOFOLLOW) == 0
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

    /// Strips the file's metadata and writes `tags` (nil: nothing) in its place.
    private static func rewrite(at path: String, tags: Tags?, keepComfy: Bool) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: url) else { return false }
        let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date

        let rewritten = PNGChunks.isPNG(data)
            ? rewrittenPNG(data, tags: tags, keepComfy: keepComfy)
            : rewrittenViaImageIO(data, tags: tags)
        guard let rewritten else {
            logger.warning("Left an image's metadata as it was: not a whole image ImageIO can rewrite")
            return false
        }
        guard rewritten != data else { return true }
        do {
            try rewritten.write(to: url, options: .atomic)
        } catch {
            logger.warning("Could not rewrite an image's metadata: \(error.localizedDescription)")
            return false
        }
        if let date {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        }
        return true
    }

    /// The PNG with every text and `eXIf` chunk removed (ComfyUI's kept when
    /// `keepComfy`) and the block's chunks placed before the pixels. Nil when
    /// the file is not a whole PNG.
    private static func rewrittenPNG(_ data: Data, tags: Tags?, keepComfy: Bool) -> Data? {
        guard let chunks = PNGChunks.parse(data) else { return nil }
        let kept = chunks.filter { chunk in
            !PNGChunks.metadataTypes.contains(chunk.type)
                || keepComfy && chunk.keyword.map { comfyKeywords.contains($0) } == true
        }
        var added: [PNGChunks.Chunk] = []
        if let tags {
            if let comment = tags.userComment {
                added.append(PNGChunks.exifChunk(userComment: comment))
            }
            added.append(PNGChunks.xmpChunk(xmpPacket(tags)))
        }
        return PNGChunks.assemble(PNGChunks.inserting(added, into: kept))
    }

    /// The image re-emitted with only `tags` (and its orientation) as metadata.
    /// ImageIO writes `exif:UserComment` to the EXIF block as well as to XMP.
    private static func rewrittenViaImageIO(_ data: Data, tags: Tags?) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) else { return nil }
        let metadata: CGMutableImageMetadata
        if var tags {
            // ImageIO stores UserComment as ASCII and turns anything else into `?`.
            tags.userComment = tags.userComment.map { asciiEscaped($0) }
            guard let parsed = CGImageMetadataCreateFromXMPData(Data(xmpPacket(tags).utf8) as CFData),
                  let copy = CGImageMetadataCreateMutableCopy(parsed) else { return nil }
            metadata = copy
        } else {
            metadata = CGImageMetadataCreateMutable()
        }
        // Replacing the metadata drops the orientation tag too, which would turn
        // a camera photo on its side.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let orientation = properties?[kCGImagePropertyOrientation] as? Int, orientation != 1 {
            CGImageMetadataSetValueWithPath(metadata, nil, "tiff:Orientation" as CFString, "\(orientation)" as CFString)
        }

        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type, CGImageSourceGetCount(source), nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeXMP: tags == nil,
            kCGImageMetadataShouldExcludeGPS: true,
        ]
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else { return nil }
        return out as Data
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

    /// `text` as XML character data: markup characters escaped, and the control
    /// characters XML 1.0 cannot hold dropped.
    private static func escaped(_ text: String) -> String {
        let allowed = String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 || scalar == "\t" || scalar == "\n" || scalar == "\r"
        }))
        return allowed
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
