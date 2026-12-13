import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing
import UniformTypeIdentifiers

/// Export… writes copies in a chosen format; the original is never touched and
/// a clear box never leaves the prompt behind. Fixtures live in a fresh temp folder.
struct ImageExporterTests {
    static let oldComment = #"{"prompt":"a fox","path":"/Users/x/in.png"}"#

    let root = FakeRuntime.tempDirectory("ImageExporterTests")
    let fm = FileManager.default

    /// A PNG carrying mflux's old EXIF block (an absolute path in its UserComment).
    func oldMfluxImage(_ name: String, sidecar: Bool = true) throws -> String {
        let url = root.appendingPathComponent(name)
        let props: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: Self.oldComment]]
        try TestImages.write(TestImages.bitmap(), to: url, type: UTType.png.identifier, properties: props)
        if sidecar {
            try Data(#"{"prompt":"a fox","imagePath":"/Users/x/in.png"}"#.utf8)
                .write(to: MetadataSidecar.sidecarURL(for: url.path))
        }
        return url.path
    }

    func userComment(_ path: String) -> String? {
        TestImages.userComment(path)
    }

    func sourceType(_ path: String) -> String? {
        TestImages.xmpValue(path, "Iptc4xmpExt:DigitalSourceType")
    }

    func contains(_ path: String, _ text: String) throws -> Bool {
        try Data(contentsOf: URL(fileURLWithPath: path)).range(of: Data(text.utf8)) != nil
    }

    @Test func tickedPNGExportOfAnOldFileHasNoAbsolutePath() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let out = root.appendingPathComponent("out.png")

        #expect(ImageExporter.export(path, to: out, format: .png, includeSettings: true))

        #expect(userComment(out.path)?.contains("fox") == true)
        #expect(try !contains(out.path, "/Users/x"))
    }

    @Test func clearedExportHasProvenanceOnly() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let out = root.appendingPathComponent("out.png")

        #expect(ImageExporter.export(path, to: out, format: .png, includeSettings: false))

        #expect(userComment(out.path) == nil)
        #expect(try !contains(out.path, "fox"))
        #expect(sourceType(out.path) != nil)
    }

    @Test func jpegExportIsAJPEGWithTheBlock() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let out = root.appendingPathComponent("out.jpg")

        #expect(ImageExporter.export(path, to: out, format: .jpeg, includeSettings: true))

        let magic = try Data(contentsOf: out).prefix(3)
        #expect(Array(magic) == [0xFF, 0xD8, 0xFF])
        #expect(userComment(out.path)?.contains("fox") == true)
        #expect(try !contains(out.path, "/Users/x"))
    }

    @Test func clearedJPEGExportHasNoPrompt() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let out = root.appendingPathComponent("out.jpg")

        #expect(ImageExporter.export(path, to: out, format: .jpeg, includeSettings: false))

        #expect(userComment(out.path) == nil)
        #expect(try !contains(out.path, "fox"))
        #expect(sourceType(out.path) != nil)
    }

    func hasAttribute(_ name: String, _ path: String) -> Bool {
        getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    func setAttribute(_ name: String, _ path: String) {
        let value = Data("1".utf8)
        _ = value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
    }

    func privateAttributes(_ path: String) -> [Bool] {
        [GalleryCulling.flagAttr, GalleryCulling.ratingAttr, "com.apple.metadata:_kMDItemUserTags"]
            .map { hasAttribute($0, path) }
    }

    /// A 4×4 image with an alpha channel, fully transparent unless `opaque`.
    func alphaPNG(_ name: String, opaque: Bool = false, orientation: Int? = nil) throws -> String {
        let url = root.appendingPathComponent(name)
        let rep = try TestImages.bitmap(height: 2)
        if opaque {
            for x in 0 ..< 4 {
                for y in 0 ..< 2 {
                    rep.setColor(.red, atX: x, y: y)
                }
            }
        }
        var props: [CFString: Any] = [:]
        if let orientation {
            props[kCGImagePropertyOrientation] = orientation
        }
        try TestImages.write(rep, to: url, type: UTType.png.identifier, properties: props)
        return url.path
    }

    func pixelSize(_ path: String) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        return (props[kCGImagePropertyPixelWidth] as? Int ?? 0, props[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    @Test func exportNeverOverwritesAnExistingFileInAnyFormat() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        for format in ExportFormat.allCases {
            let out = root.appendingPathComponent("keep.\(format.fileExtension)")
            try Data("keep".utf8).write(to: out)
            #expect(!ImageExporter.export(path, to: out, format: format, includeSettings: true))
            #expect(try String(contentsOf: out, encoding: .utf8) == "keep")
        }
    }

    @Test func privateAttributesNeverReachAnExport() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        GalleryCulling.writeFlag(.pick, path: path)
        setAttribute(GalleryCulling.ratingAttr, path)
        setAttribute("com.apple.metadata:_kMDItemUserTags", path)
        #expect(privateAttributes(path) == [true, true, true])
        let cases: [(name: String, format: ExportFormat)] = [
            ("ticked.png", .png), ("clear.png", .png), ("a.jpg", .jpeg), ("b.jpg", .jpeg),
        ]
        for (index, (name, format)) in cases.enumerated() {
            let include = index.isMultiple(of: 2)
            let out = root.appendingPathComponent(name)
            #expect(ImageExporter.export(path, to: out, format: format, includeSettings: include))
            #expect(privateAttributes(out.path) == [false, false, false], "\(name)")
        }
    }

    @Test func aClearPNGWithNoSidecarComesOutCleaned() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png", sidecar: false)
        let out = root.appendingPathComponent("out.png")

        #expect(ImageExporter.export(path, to: out, format: .png, includeSettings: false))

        #expect(userComment(out.path) == nil)
        #expect(try !contains(out.path, "/Users/x"))
        #expect(try !contains(out.path, "fox"))
    }

    @Test func aTickedReencodeWithNoSidecarKeepsTheComment() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png", sidecar: false)
        let ticked = root.appendingPathComponent("ticked.jpg")
        let clear = root.appendingPathComponent("clear.jpg")

        #expect(ImageExporter.export(path, to: ticked, format: .jpeg, includeSettings: true))
        #expect(ImageExporter.export(path, to: clear, format: .jpeg, includeSettings: false))

        #expect(userComment(ticked.path)?.contains("fox") == true)
        #expect(userComment(clear.path) == nil)
        #expect(try !contains(clear.path, "fox"))
    }

    /// ImageIO writes UserComment as ASCII, so raw "café" would come out "caf?":
    /// escaped, a carried comment that isn't JSON still says what it said.
    @Test func aCarriedCommentThatIsNotJSONKeepsWhatItSays() throws {
        defer { try? fm.removeItem(at: root) }
        let url = root.appendingPathComponent("a.png")
        try TestImages.write(TestImages.bitmap(), to: url, type: UTType.png.identifier, properties: [:])
        let raw = "café at dusk"
        let packet = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description rdf:about="" xmlns:exif="http://ns.adobe.com/exif/1.0/">\
        <exif:UserComment><rdf:Alt><rdf:li xml:lang="x-default">\(raw)</rdf:li></rdf:Alt></exif:UserComment>\
        </rdf:Description></rdf:RDF></x:xmpmeta>
        """
        let chunks = try #require(PNGChunks.parse(Data(contentsOf: url)))
        try PNGChunks.assemble(PNGChunks.inserting([PNGChunks.xmpChunk(packet)], into: chunks)).write(to: url)
        let out = root.appendingPathComponent("out.jpg")

        #expect(ImageExporter.export(url.path, to: out, format: .jpeg, includeSettings: true))

        #expect(TestImages.xmpValue(out.path, "exif:UserComment") == #"caf\u00e9 at dusk"#)
    }

    @Test func aTickedPNGKeepsComfyChunks() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let chunks = try #require(PNGChunks.parse(data))
        let comfy = ["prompt", "workflow"].map { PNGChunks.textChunk(keyword: $0, text: #"{"x":1}"#) }
        try PNGChunks.assemble(PNGChunks.inserting(comfy, into: chunks)).write(to: URL(fileURLWithPath: path))
        let ticked = root.appendingPathComponent("ticked.png")
        let clear = root.appendingPathComponent("clear.png")

        #expect(ImageExporter.export(path, to: ticked, format: .png, includeSettings: true))
        #expect(ImageExporter.export(path, to: clear, format: .png, includeSettings: false))

        let keywords = try #require(PNGChunks.parse(Data(contentsOf: ticked))).filter { $0.type == "tEXt" }.map(\.keyword)
        #expect(Set(keywords.compactMap(\.self)) == ["prompt", "workflow"])
        #expect(try !contains(clear.path, #"{"x":1}"#))
    }

    @Test func replacingAnExistingFileSwapsItInAndLeavesNoTemp() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let out = root.appendingPathComponent("out.jpg")
        try Data("old".utf8).write(to: out)

        #expect(ImageExporter.exportReplacing(path, to: out, format: .jpeg, includeSettings: false))

        #expect(try Array(Data(contentsOf: out).prefix(3)) == [0xFF, 0xD8, 0xFF])
        #expect(try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".") && $0.hasSuffix(".jpg") }.isEmpty)
    }

    @Test func aFailedReplaceKeepsTheOldFileAndLeavesNoTemp() throws {
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let out = root.appendingPathComponent("out.jpg")
        try Data("old".utf8).write(to: out)
        let before = try Set(fm.contentsOfDirectory(atPath: root.path))

        #expect(!ImageExporter.exportReplacing(
            root.appendingPathComponent("none.png").path,
            to: out,
            format: .jpeg,
            includeSettings: false
        ))

        #expect(try String(contentsOf: out, encoding: .utf8) == "old")
        #expect(try Set(fm.contentsOfDirectory(atPath: root.path)) == before)
    }

    @Test func theChosenFileIsTheSourceWhenItsPathsMatch() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        #expect(ImageExporter.isSource(URL(fileURLWithPath: path), among: [path]))
        #expect(ImageExporter.isSource(root.appendingPathComponent("./x/../a.png"), among: [path]))
        #expect(!ImageExporter.isSource(root.appendingPathComponent("b.png"), among: [path]))
    }

    /// On a case-insensitive volume the save panel can return another spelling of the source.
    @Test func anotherSpellingOfTheSourceIsTheSource() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("Fox.png")
        let other = root.appendingPathComponent("fox.png")
        // The variant names the same file only where the volume ignores case.
        guard fm.fileExists(atPath: other.path) else { return }
        #expect(ImageExporter.isSource(other, among: [path]))
    }

    @Test func aJPEGExportPutsTransparentPixelsOnWhite() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try alphaPNG("t.png")
        let out = root.appendingPathComponent("t.jpg")

        #expect(ImageExporter.export(path, to: out, format: .jpeg, includeSettings: false))

        let rep = try #require(NSBitmapImageRep(data: Data(contentsOf: out)))
        let color = try #require(rep.colorAt(x: 1, y: 1)?.usingColorSpace(.deviceRGB))
        #expect(color.redComponent > 0.95 && color.greenComponent > 0.95 && color.blueComponent > 0.95)
    }

    @Test func aReencodeKeepsTheSourcesOrientation() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try alphaPNG("o.png", opaque: true, orientation: 6)
        let out = root.appendingPathComponent("o.jpg")

        #expect(ImageExporter.export(path, to: out, format: .jpeg, includeSettings: false))

        let source = try #require(CGImageSourceCreateWithURL(out as CFURL, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(props[kCGImagePropertyOrientation] as? Int == 6)
    }

    @Test func aFailedExportLeavesNothingBehind() throws {
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let missing = root.appendingPathComponent("none.png").path
        let out = root.appendingPathComponent("out.jpg")

        #expect(!ImageExporter.export(missing, to: out, format: .jpeg, includeSettings: false))
        #expect(!fm.fileExists(atPath: out.path))
    }
}

/// Export as PNG of a source that is not a PNG, the HEIC re-encode, and where
/// a single export is built before it lands.
extension ImageExporterTests {
    /// A 1×1 lossy WebP: ImageIO reads WebP but cannot write it.
    static let webp = Data(base64Encoded: "UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoBAAEAAwA0JaQAA3AA/vuUAAA=")

    func type(_ url: URL) -> String? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
    }

    /// A JPEG with mflux's old block, beside a sidecar.
    func oldMfluxJPEG(_ name: String) throws -> String {
        let png = try oldMfluxImage("src-\(name).png", sidecar: false)
        let url = root.appendingPathComponent(name)
        #expect(ImageExporter.export(png, to: url, format: .jpeg, includeSettings: true))
        try Data(#"{"prompt":"a fox","imagePath":"/Users/x/in.png"}"#.utf8)
            .write(to: MetadataSidecar.sidecarURL(for: url.path))
        return url.path
    }

    @Test func aJPEGExportedAsPNGIsAPNG() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxJPEG("a.jpg")
        #expect(type(URL(fileURLWithPath: path)) == UTType.jpeg.identifier)
        for include in [true, false] {
            let out = root.appendingPathComponent("out-\(include).png")

            #expect(ImageExporter.export(path, to: out, format: .png, includeSettings: include))

            #expect(type(out) == UTType.png.identifier, "ticked: \(include)")
            #expect(try !contains(out.path, "/Users/x"))
            #expect((userComment(out.path)?.contains("fox") == true) == include)
            #expect(sourceType(out.path) != nil)
        }
    }

    @Test func aWebPExportedAsPNGIsAPNG() throws {
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let webp = root.appendingPathComponent("a.webp")
        try #require(Self.webp).write(to: webp)
        let withSidecar = root.appendingPathComponent("b.webp")
        try #require(Self.webp).write(to: withSidecar)
        try Data(#"{"prompt":"a fox"}"#.utf8).write(to: MetadataSidecar.sidecarURL(for: withSidecar.path))
        let cases: [(source: URL, include: Bool)] = [(webp, true), (webp, false), (withSidecar, true), (withSidecar, false)]
        for (index, (source, include)) in cases.enumerated() {
            let out = root.appendingPathComponent("out-\(index).png")

            #expect(ImageExporter.export(source.path, to: out, format: .png, includeSettings: include), "case \(index)")

            #expect(type(out) == UTType.png.identifier, "case \(index)")
        }
    }

    /// A HEIC with the box clear and no sidecar: a fresh encode, no prompt.
    @Test func aClearHEICExportWithNoSidecarHasNoPrompt() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png", sidecar: false)
        let out = root.appendingPathComponent("out.heic")

        #expect(ImageExporter.export(path, to: out, format: .heic, includeSettings: false))

        #expect(type(out) == UTType.heic.identifier)
        #expect(userComment(out.path) == nil)
        #expect(try !contains(out.path, "fox"))
        #expect(try !contains(out.path, "/Users/x"))
    }

    /// A save panel grants the chosen file only: the export is built and
    /// rewritten elsewhere, and only the finished file lands in the folder.
    @Test func exportStagesOutsideTheDestinationFolder() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let folder = root.appendingPathComponent("chosen", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = folder.appendingPathComponent("old.png")
        try Data("old".utf8).write(to: existing)
        for (name, format) in [("new.png", ExportFormat.png), ("old.png", .png), ("new.jpg", .jpeg)] {
            let out = folder.appendingPathComponent(name)
            let before = try Set(fm.contentsOfDirectory(atPath: folder.path))
            var staged: URL?

            let done = ImageExporter.exportReplacing(path, to: out, format: format, includeSettings: true) { file in
                staged = file
                // Built in full, the export still isn't in the folder, and nothing else is.
                #expect(file.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL)
                #expect((try? Set(fm.contentsOfDirectory(atPath: folder.path))) == before)
            }

            #expect(done, "\(name)")
            #expect(staged != nil)
            #expect(try Set(fm.contentsOfDirectory(atPath: folder.path)) == before.union([name]))
            #expect(staged.map { !fm.fileExists(atPath: $0.deletingLastPathComponent().path) } == true)
        }
        #expect(try Data(contentsOf: existing).prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
    }

    /// An image another tool tagged, with no sidecar of ours: a re-encode keeps
    /// its AI tag whichever way the box is set.
    @Test(arguments: [true, false])
    func aReencodeOfAnImageWithNoSidecarKeepsItsAITag(includeSettings: Bool) throws {
        defer { try? fm.removeItem(at: root) }
        let path = try TestImages.write("tagged.png", in: root)
        let tag = EmbeddedMetadata(userComment: nil, sourceType: .compositeWithTrainedAlgorithmicMedia, creatorTool: "Other 2")
        #expect(ImageMetadataWriter.embed(tag, at: path))
        let out = root.appendingPathComponent("out.jpg")

        #expect(ImageExporter.export(path, to: out, format: .jpeg, includeSettings: includeSettings))

        #expect(sourceType(out.path) == DigitalSourceType.compositeWithTrainedAlgorithmicMedia.uri)
        #expect(TestImages.xmpValue(out.path, "xmp:CreatorTool") == "Other 2")
    }

    /// A name taken in the folder after it was picked is left alone: the export
    /// fails, and neither the file there nor a staging file is left changed.
    @Test func exportNewNeverTouchesAFileMadeAtItsName() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let folder = root.appendingPathComponent("chosen", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let taken = folder.appendingPathComponent("taken.png")
        try Data("theirs".utf8).write(to: taken)
        let fresh = folder.appendingPathComponent("fresh.jpg")

        #expect(!ImageExporter.exportNew(path, to: taken, format: .png, includeSettings: true))
        #expect(ImageExporter.exportNew(path, to: fresh, format: .jpeg, includeSettings: false))

        #expect(try String(contentsOf: taken, encoding: .utf8) == "theirs")
        #expect(try Set(fm.contentsOfDirectory(atPath: folder.path)) == ["taken.png", "fresh.jpg"])
    }

    /// An image reached through a symbolic link exports as the image, not a link.
    @Test func aLinkedImageExportsAsTheImage() throws {
        defer { try? fm.removeItem(at: root) }
        let real = try TestImages.write("real.png", in: root)
        let link = root.appendingPathComponent("link.png")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "real.png")
        let out = root.appendingPathComponent("out", isDirectory: true).appendingPathComponent("link.png")
        try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)

        #expect(ImageExporter.export(link.path, to: out, format: .png, includeSettings: true))

        let type = try fm.attributesOfItem(atPath: out.path)[.type] as? FileAttributeType
        #expect(type == .typeRegular)
        #expect(try Data(contentsOf: out) == Data(contentsOf: URL(fileURLWithPath: real)))
    }
}
