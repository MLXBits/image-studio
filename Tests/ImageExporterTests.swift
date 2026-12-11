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
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let cg = try #require(rep.cgImage)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        let props: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: Self.oldComment]]
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        if sidecar {
            try Data(#"{"prompt":"a fox","imagePath":"/Users/x/in.png"}"#.utf8)
                .write(to: MetadataSidecar.sidecarURL(for: url.path))
        }
        return url.path
    }

    func userComment(_ path: String) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return nil }
        return exif[kCGImagePropertyExifUserComment] as? String
    }

    func sourceType(_ path: String) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return nil }
        return CGImageMetadataCopyStringValueWithPath(
            metadata, nil, "Iptc4xmpExt:DigitalSourceType" as CFString
        ) as String?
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
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        if opaque {
            for x in 0 ..< 4 {
                for y in 0 ..< 2 {
                    rep.setColor(.red, atX: x, y: y)
                }
            }
        }
        let cg = try #require(rep.cgImage)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        var props: [CFString: Any] = [:]
        if let orientation {
            props[kCGImagePropertyOrientation] = orientation
        }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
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
