import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing

/// The one writer that embeds the app's block into image files and cleans them:
/// PNG chunk by chunk, other formats through ImageIO. Every fixture lives in a
/// fresh temporary folder.
struct ImageMetadataWriterTests {
    private static let comfyGraph = #"{"x":1}"#
    private static let xmpKeyword = "XML:com.adobe.xmp"

    private let root = FakeRuntime.tempDirectory("ImageMetadataWriterTests")
    private let fm = FileManager.default

    private func block(_ prompt: String?, _ type: DigitalSourceType = .trainedAlgorithmicMedia) -> EmbeddedMetadata {
        EmbeddedMetadata(
            userComment: prompt.map { #"{"prompt":"\#($0)"}"# }, sourceType: type, creatorTool: "T 1"
        )
    }

    /// A real 4×4 image in `format`, written as `name`.
    private func image(_ name: String, _ format: NSBitmapImageRep.FileType = .png) throws -> String {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let data = try #require(rep.representation(using: format, properties: [:]))
        return try write(name, data)
    }

    private func write(_ name: String, _ data: Data) throws -> String {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url.path
    }

    /// A PNG as ComfyUI writes it: `prompt` and `workflow` text chunks.
    private func comfyImage(_ name: String) throws -> String {
        let path = try image(name)
        let chunks = try #require(PNGChunks.parse(Data(contentsOf: URL(fileURLWithPath: path))))
        let comfy = ["prompt", "workflow"].map { PNGChunks.textChunk(keyword: $0, text: Self.comfyGraph) }
        try PNGChunks.assemble(PNGChunks.inserting(comfy, into: chunks)).write(to: URL(fileURLWithPath: path))
        return path
    }

    private func sidecar(for path: String, _ json: String) throws {
        try Data(json.utf8).write(to: MetadataSidecar.sidecarURL(for: path))
    }

    private func bytes(_ path: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path))
    }

    private func chunks(_ path: String) throws -> [PNGChunks.Chunk] {
        try #require(PNGChunks.parse(bytes(path)))
    }

    private func chunks(_ path: String, _ type: String, keyword: String? = nil) throws -> [PNGChunks.Chunk] {
        try chunks(path).filter { $0.type == type && (keyword == nil || $0.keyword == keyword) }
    }

    private func userComment(_ path: String) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return nil }
        return exif[kCGImagePropertyExifUserComment] as? String
    }

    private func xmpValue(_ path: String, _ key: String) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return nil }
        return CGImageMetadataCopyStringValueWithPath(metadata, nil, key as CFString) as String?
    }

    private func sourceType(_ path: String) -> String? {
        xmpValue(path, "Iptc4xmpExt:DigitalSourceType")
    }

    // MARK: Embedding

    @Test func embedWritesUserCommentAndProvenanceAndKeepsPixels() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        let pixels = try chunks(path, "IDAT")
        let others = try chunks(path).filter { !PNGChunks.metadataTypes.contains($0.type) }

        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))

        #expect(try chunks(path, "IDAT") == pixels)
        #expect(try chunks(path).filter { !PNGChunks.metadataTypes.contains($0.type) } == others)
        #expect(userComment(path)?.contains("fox") == true)
        #expect(sourceType(path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
        #expect(xmpValue(path, "xmp:CreatorTool") == "T 1")
        #expect(xmpValue(path, "exif:UserComment")?.contains("fox") == true)
        // Both new chunks sit before the pixels.
        let types = try chunks(path).map(\.type)
        let firstIDAT = try #require(types.firstIndex(of: "IDAT"))
        #expect(try #require(types.firstIndex(of: "eXIf")) < firstIDAT)
        #expect(try #require(types.firstIndex(of: "iTXt")) < firstIDAT)
    }

    @Test func reEmbeddingReplacesTheOldBlock() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")

        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
        #expect(ImageMetadataWriter.embed(block("a hen", .compositeWithTrainedAlgorithmicMedia), at: path))

        #expect(try chunks(path, "eXIf").count == 1)
        #expect(try chunks(path, "iTXt", keyword: Self.xmpKeyword).count == 1)
        #expect(userComment(path)?.contains("hen") == true)
        #expect(userComment(path)?.contains("fox") == false)
        #expect(sourceType(path) == DigitalSourceType.compositeWithTrainedAlgorithmicMedia.uri)
    }

    @Test func provenanceOnlyEmbedWritesNoComment() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")

        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
        #expect(ImageMetadataWriter.embed(block(nil), at: path))

        #expect(try chunks(path, "eXIf").isEmpty)
        #expect(userComment(path) == nil)
        #expect(xmpValue(path, "exif:UserComment") == nil)
        #expect(sourceType(path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
    }

    @Test func comfyChunksSurviveEmbedWithSettings() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try comfyImage("a.png")
        let comfy = try chunks(path, "tEXt")
        #expect(comfy.count == 2)

        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))

        #expect(try chunks(path, "tEXt") == comfy)
        #expect(userComment(path)?.contains("fox") == true)
    }

    @Test func comfyChunksAreDroppedWhenSettingsAreOff() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try comfyImage("a.png")

        #expect(ImageMetadataWriter.embed(block(nil), at: path))

        #expect(try chunks(path, "tEXt").isEmpty)
        #expect(sourceType(path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
    }

    // MARK: Cleaning

    @Test func cleanRemovesSettingsAndComfyButKeepsProvenanceForASidecarImage() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try comfyImage("a.png")
        try sidecar(for: path, #"{"prompt":"a fox","imagePath":"/tmp/in.png"}"#)
        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))

        #expect(ImageMetadataWriter.clean(at: path))

        #expect(try chunks(path, "tEXt").isEmpty)
        #expect(try chunks(path, "eXIf").isEmpty)
        #expect(userComment(path) == nil)
        // The source type comes from the sidecar (it took an image), not the old tag.
        #expect(sourceType(path) == DigitalSourceType.compositeWithTrainedAlgorithmicMedia.uri)
        #expect(xmpValue(path, "xmp:CreatorTool") == EmbeddedMetadata.appCreatorTool)
    }

    @Test func cleanAddsNoProvenanceToAPhotoWithoutSidecarOrTag() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("photo.png")
        let comment = PNGChunks.textChunk(keyword: "Comment", text: "taken at home")
        try PNGChunks.assemble(PNGChunks.inserting([comment], into: chunks(path))).write(to: URL(fileURLWithPath: path))

        #expect(ImageMetadataWriter.clean(at: path))

        #expect(try chunks(path).allSatisfy { !PNGChunks.metadataTypes.contains($0.type) })
        #expect(ImageMetadataWriter.existingSourceType(at: path) == nil)
    }

    @Test func cleanKeepsAnExistingTagOnAFileWithoutSidecar() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        // A tag another app wrote, outside the values this app writes.
        let capture = "http://cv.iptc.org/newscodes/digitalsourcetype/digitalCapture"
        let packet = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description rdf:about="" xmlns:Iptc4xmpExt="http://iptc.org/std/Iptc4xmpExt/2008-02-29/" \
        xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">\
        <Iptc4xmpExt:DigitalSourceType>\(capture)</Iptc4xmpExt:DigitalSourceType>\
        <xmp:CreatorTool>Camera 2</xmp:CreatorTool><dc:format>image/png</dc:format>\
        </rdf:Description></rdf:RDF></x:xmpmeta>
        """
        let xmp = PNGChunks.xmpChunk(packet)
        try PNGChunks.assemble(PNGChunks.inserting([xmp], into: chunks(path))).write(to: URL(fileURLWithPath: path))
        #expect(ImageMetadataWriter.existingSourceType(at: path) == capture)

        #expect(ImageMetadataWriter.clean(at: path))

        #expect(ImageMetadataWriter.existingSourceType(at: path) == capture)
        #expect(xmpValue(path, "xmp:CreatorTool") == "Camera 2")
        #expect(xmpValue(path, "dc:format") == nil)
        #expect(try chunks(path, "iTXt").count == 1)
    }

    @Test func cleaningACleanFileLeavesItsBytes() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        #expect(ImageMetadataWriter.clean(at: path))
        let once = try bytes(path)

        #expect(ImageMetadataWriter.clean(at: path))

        #expect(try bytes(path) == once)
    }

    @Test func cleanCopyLeavesTheOriginalUntouched() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try comfyImage("a.png")
        try sidecar(for: path, #"{"prompt":"a fox"}"#)
        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
        let original = try bytes(path)
        let outgoing = root.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: outgoing, withIntermediateDirectories: true)
        let copy = outgoing.appendingPathComponent("a.png")

        #expect(ImageMetadataWriter.cleanCopy(of: path, to: copy))

        #expect(try bytes(path) == original)
        #expect(userComment(copy.path) == nil)
        #expect(try chunks(copy.path, "tEXt").isEmpty)
        // Provenance comes from the original's sidecar; the copy has none of its own.
        #expect(!fm.fileExists(atPath: MetadataSidecar.sidecarURL(for: copy.path).path))
        #expect(sourceType(copy.path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
    }

    /// Cull flags and ratings are never exported: the copy carries no extended
    /// attributes, whether or not it needed a rewrite.
    @Test func cleanCopyCarriesNoExtendedAttributes() throws {
        defer { try? fm.removeItem(at: root) }
        let tagged = try comfyImage("tagged.png") // needs a rewrite
        let plain = try image("plain.png")
        #expect(ImageMetadataWriter.clean(at: plain)) // already clean: the copy is not rewritten
        let outgoing = root.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: outgoing, withIntermediateDirectories: true)

        for path in [tagged, plain] {
            GalleryCulling.writeFlag(.pick, path: path)
            GalleryCulling.writeRating(4, path: path)
            let copy = outgoing.appendingPathComponent((path as NSString).lastPathComponent)

            #expect(ImageMetadataWriter.cleanCopy(of: path, to: copy))

            #expect(listxattr(copy.path, nil, 0, XATTR_NOFOLLOW) == 0)
            #expect(GalleryCulling.readFlag(path: path) == .pick)
            #expect(GalleryCulling.readRating(path: path) == 4)
        }
    }

    // MARK: Other formats

    @Test func jpegEmbedAndCleanRoundTrip() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.jpg", .jpeg)

        #expect(ImageMetadataWriter.embed(block("a fox", .compositeWithTrainedAlgorithmicMedia), at: path))

        #expect(userComment(path)?.contains("fox") == true)
        #expect(sourceType(path) == DigitalSourceType.compositeWithTrainedAlgorithmicMedia.uri)
        #expect(xmpValue(path, "xmp:CreatorTool") == "T 1")

        #expect(ImageMetadataWriter.clean(at: path))

        #expect(userComment(path) == nil)
        #expect(xmpValue(path, "exif:UserComment") == nil)
        // No sidecar, so the tag the file carried is kept.
        #expect(sourceType(path) == DigitalSourceType.compositeWithTrainedAlgorithmicMedia.uri)
        #expect(NSImage(contentsOfFile: path)?.representations.first?.pixelsWide == 4)
    }

    /// ImageIO writes the EXIF UserComment as ASCII, turning anything else into
    /// `?`. The JSON's non-ASCII characters go in as escapes, so the comment still
    /// parses to the prompt as typed.
    @Test func jpegCommentKeepsNonASCIIPrompts() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.jpg", .jpeg)
        let prompt = "a fox — ünï 🦊"

        #expect(ImageMetadataWriter.embed(block(prompt), at: path))

        for comment in [userComment(path), xmpValue(path, "exif:UserComment")] {
            let data = try #require(comment.map { Data($0.utf8) })
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(json["prompt"] as? String == prompt)
        }
    }

    @Test func cleanKeepsAJPEGsOrientation() throws {
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("rotated.jpg")
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let cgImage = try #require(rep.cgImage)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 51.0, kCGImagePropertyGPSLatitudeRef: "N"]
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImagePropertyOrientation: 6, kCGImagePropertyGPSDictionary: gps,
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        #expect(ImageMetadataWriter.clean(at: url.path))

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(props[kCGImagePropertyOrientation] as? Int == 6)
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
    }

    // MARK: Files left alone

    @Test func missingFileReturnsFalseAndCreatesNothing() throws {
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent("gone.png").path

        #expect(!ImageMetadataWriter.embed(block("a fox"), at: path))
        #expect(!ImageMetadataWriter.clean(at: path))
        #expect(!ImageMetadataWriter.cleanCopy(of: path, to: root.appendingPathComponent("copy.png")))
        #expect(!ImageMetadataWriter.embedFromSidecar(at: path, includeSettings: true))
        #expect(ImageMetadataWriter.existingSourceType(at: path) == nil)

        #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func truncatedPNGIsLeftAsItIs() throws {
        defer { try? fm.removeItem(at: root) }
        let whole = try bytes(comfyImage("whole.png"))
        let path = try write("cut.png", whole.prefix(whole.count - 20))
        let before = try bytes(path)

        #expect(!ImageMetadataWriter.embed(block("a fox"), at: path))
        #expect(!ImageMetadataWriter.clean(at: path))

        #expect(try bytes(path) == before)
    }

    @Test func aPNGWithNoEndChunkIsLeftAsItIs() throws {
        defer { try? fm.removeItem(at: root) }
        let whole = try bytes(comfyImage("whole.png"))
        let path = try write("cut.png", whole.prefix(whole.count - 12)) // exactly IEND gone
        let before = try bytes(path)

        #expect(!ImageMetadataWriter.clean(at: path))

        #expect(try bytes(path) == before)
    }

    // MARK: From the sidecar

    @Test func embedFromSidecarWithNoSidecarChangesNothing() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try comfyImage("a.png")
        let before = try bytes(path)

        #expect(!ImageMetadataWriter.embedFromSidecar(at: path, includeSettings: true))

        #expect(try bytes(path) == before)
    }

    @Test func embedFromSidecarReadsTheSourcesSidecar() throws {
        defer { try? fm.removeItem(at: root) }
        let original = try image("a.png")
        try sidecar(for: original, #"{"prompt":"a fox","editImagePaths":["/tmp/b.png"]}"#)
        let copy = try image("export.png")

        #expect(ImageMetadataWriter.embedFromSidecar(at: copy, sidecarOf: original, includeSettings: true))
        #expect(ImageMetadataWriter.embedFromSidecar(at: original, includeSettings: false))

        #expect(userComment(copy)?.contains("fox") == true)
        #expect(sourceType(copy) == DigitalSourceType.compositeWithTrainedAlgorithmicMedia.uri)
        #expect(xmpValue(copy, "xmp:CreatorTool") == EmbeddedMetadata.appCreatorTool)
        #expect(userComment(original) == nil)
        #expect(sourceType(original) == DigitalSourceType.compositeWithTrainedAlgorithmicMedia.uri)
    }

    // MARK: File attributes

    @Test func writesKeepTheModificationDate() throws {
        defer { try? fm.removeItem(at: root) }
        let png = try image("a.png")
        let jpeg = try image("a.jpg", .jpeg)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for path in [png, jpeg] {
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: path)

            #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
            #expect(try fm.attributesOfItem(atPath: path)[.modificationDate] as? Date == date)
            #expect(ImageMetadataWriter.clean(at: path))
            #expect(try fm.attributesOfItem(atPath: path)[.modificationDate] as? Date == date)
        }
    }

    @Test func stripKeepsTheFlagAndRating() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try comfyImage("a.png")
        GalleryCulling.writeFlag(.pick, path: path)
        GalleryCulling.writeRating(3, path: path)

        #expect(stripImageMetadata(atPath: path))

        #expect(try chunks(path, "tEXt").isEmpty)
        #expect(GalleryCulling.readFlag(path: path) == .pick)
        #expect(GalleryCulling.readRating(path: path) == 3)
    }
}
