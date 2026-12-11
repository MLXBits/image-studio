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
    func oldMfluxImage(_ name: String) throws -> String {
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
        try Data(#"{"prompt":"a fox","imagePath":"/Users/x/in.png"}"#.utf8).write(to: MetadataSidecar.sidecarURL(for: url.path))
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

    @Test func exportNeverOverwritesAnExistingFile() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try oldMfluxImage("a.png")
        let out = root.appendingPathComponent("out.png")
        try Data("keep".utf8).write(to: out)

        #expect(!ImageExporter.export(path, to: out, format: .png, includeSettings: true))

        #expect(try String(contentsOf: out, encoding: .utf8) == "keep")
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
