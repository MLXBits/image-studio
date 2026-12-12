import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing

/// The one writer that embeds the app's block into image files and cleans them:
/// PNG chunk by chunk, other formats through ImageIO. Every fixture lives in a
/// fresh temporary folder.
struct ImageMetadataWriterTests {
    static let comfyGraph = #"{"x":1}"#
    static let xmpKeyword = "XML:com.adobe.xmp"

    let root = FakeRuntime.tempDirectory("ImageMetadataWriterTests")
    let fm = FileManager.default

    func block(_ prompt: String?, _ type: DigitalSourceType = .trainedAlgorithmicMedia) -> EmbeddedMetadata {
        EmbeddedMetadata(
            userComment: prompt.map { #"{"prompt":"\#($0)"}"# }, sourceType: type, creatorTool: "T 1"
        )
    }

    /// A real 4×4 image in `format`, written as `name`.
    func image(_ name: String, _ format: NSBitmapImageRep.FileType = .png) throws -> String {
        try TestImages.write(name, in: root, format)
    }

    func write(_ name: String, _ data: Data) throws -> String {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url.path
    }

    /// A PNG as ComfyUI writes it: `prompt` and `workflow` text chunks.
    func comfyImage(_ name: String) throws -> String {
        let path = try image(name)
        let chunks = try #require(PNGChunks.parse(Data(contentsOf: URL(fileURLWithPath: path))))
        let comfy = ["prompt", "workflow"].map { PNGChunks.textChunk(keyword: $0, text: Self.comfyGraph) }
        try PNGChunks.assemble(PNGChunks.inserting(comfy, into: chunks)).write(to: URL(fileURLWithPath: path))
        return path
    }

    func sidecar(for path: String, _ json: String) throws {
        try Data(json.utf8).write(to: MetadataSidecar.sidecarURL(for: path))
    }

    func bytes(_ path: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path))
    }

    func chunks(_ path: String) throws -> [PNGChunks.Chunk] {
        try #require(PNGChunks.parse(bytes(path)))
    }

    func chunks(_ path: String, _ type: String, keyword: String? = nil) throws -> [PNGChunks.Chunk] {
        try chunks(path).filter { $0.type == type && (keyword == nil || $0.keyword == keyword) }
    }

    func userComment(_ path: String) -> String? {
        TestImages.userComment(path)
    }

    func xmpValue(_ path: String, _ key: String) -> String? {
        TestImages.xmpValue(path, key)
    }

    func sourceType(_ path: String) -> String? {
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

    /// The eXIf chunk read as TIFF, not through ImageIO (whose merged view the
    /// XMP copy alone would satisfy).
    @Test func exifChunkIsAWellFormedTIFFBlock() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
        let tiff = try [UInt8](#require(chunks(path, "eXIf").first).payload)
        func u16(_ at: Int) -> Int {
            Int(tiff[at]) | Int(tiff[at + 1]) << 8
        }
        func u32(_ at: Int) -> Int {
            u16(at) | u16(at + 2) << 16
        }

        #expect(tiff.prefix(4) == [0x49, 0x49, 0x2A, 0x00]) // "II", 42
        #expect(u32(4) == 8)
        // IFD0: one entry, the Exif IFD pointer (LONG, count 1), and no next IFD.
        #expect(u16(8) == 1)
        #expect([u16(10), u16(12), u32(14)] == [0x8769, 4, 1] as [Int])
        #expect(u32(22) == 0)
        let exif = u32(18)
        #expect(exif % 2 == 0)
        try #require(exif + 30 <= tiff.count) // count, two entries, next-IFD offset
        // Exif IFD: ExifVersion, then UserComment (sorted by tag), and no next IFD.
        #expect(u16(exif) == 2)
        let version = exif + 2, entry = exif + 14
        #expect([u16(version), u16(version + 2), u32(version + 4)] == [0x9000, 7, 4] as [Int])
        #expect(Array(tiff[version + 8 ..< version + 12]) == Array("0232".utf8))
        let comment = Array("ASCII".utf8) + [0, 0, 0] + Array(#"{"prompt":"a fox"}"#.utf8)
        #expect([u16(entry), u16(entry + 2), u32(entry + 4)] == [0x9286, 7, comment.count] as [Int])
        #expect(u32(exif + 26) == 0)
        let offset = u32(entry + 8)
        #expect(offset % 2 == 0 && offset >= exif + 30)
        try #require(offset + comment.count <= tiff.count)
        #expect(Array(tiff[offset ..< offset + comment.count]) == comment)
    }

    /// XML 1.0 cannot hold a C0 control or U+FFFF: both are dropped from the
    /// packet, so it still parses. The eXIf copy keeps the comment as given.
    @Test func pngPacketDropsXMLForbiddenCharacters() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")

        #expect(ImageMetadataWriter.embed(block("a fox\u{1}\u{FFFF}"), at: path))

        let xmp = try #require(chunks(path, "iTXt", keyword: Self.xmpKeyword).first)
        let packet = try #require(String(bytes: xmp.payload, encoding: .utf8))
        #expect(!packet.unicodeScalars.contains("\u{1}"))
        #expect(!packet.unicodeScalars.contains("\u{FFFF}"))
        #expect(sourceType(path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
        #expect(xmpValue(path, "exif:UserComment")?.contains("a fox") == true)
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

    /// A run's embed is queued when its image lands. If another file has taken
    /// the path since (Remove Prompt and Settings puts one there), it is left alone.
    @Test func anEmbedForAFileSinceReplacedLeavesTheNewOneAlone() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.png")
        let landed = try #require(GalleryTrash.fileNumber(of: path))
        let other = try image("b.png")
        try fm.removeItem(atPath: path)
        try fm.moveItem(atPath: other, toPath: path)
        // A sidecar, so only the file check can stop the embed.
        try sidecar(for: path, #"{"prompt":"a fox"}"#)
        let before = try bytes(path)

        #expect(!ImageMetadataWriter.embedFromSidecar(at: path, includeSettings: true, onlyIfFile: landed))
        #expect(!ImageMetadataWriter.embed(block("a fox"), at: path, onlyIfFile: landed))
        #expect(try bytes(path) == before)
        #expect(ImageMetadataWriter.embed(block("a fox"), at: path, onlyIfFile: GalleryTrash.fileNumber(of: path)))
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
}
