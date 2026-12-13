import Foundation
import ImageIO
@testable import MLXBits_Image_Studio
import Testing
import UniformTypeIdentifiers

/// HIG-W6-10/-22: which files count as a source image, and how one mflux can't
/// read becomes one it can.
struct SourceImageFormatTests {
    private let root = FakeRuntime.tempDirectory("SourceImageFormatTests")

    @Test func acceptsImageTypesOnly() {
        for name in ["a.png", "a.JPG", "a.webp", "a.heic", "a.tiff", "a.gif"] {
            #expect(SourceImageFormat.isAcceptable(URL(fileURLWithPath: "/tmp/\(name)")), "\(name)")
        }
        for name in ["a.txt", "a.safetensors", "a"] {
            #expect(!SourceImageFormat.isAcceptable(URL(fileURLWithPath: "/tmp/\(name)")), "\(name)")
        }
    }

    @Test func nativeFormatPassesThrough() throws {
        let png = try TestImages.write("in.png", in: root)
        #expect(try SourceImageFormat.usablePath(for: png, tempPrefix: "t", directory: root) == png)
    }

    @Test func tiffConvertsToPNG() throws {
        let tiff = try TestImages.write("in.tiff", in: root, .tiff)
        let converted = try #require(try SourceImageFormat.usablePath(for: tiff, tempPrefix: "t", directory: root))
        #expect(converted != tiff)
        #expect(converted.hasSuffix(".png"))
        let source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: converted) as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
    }

    @Test func nonImageGivesNil() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let text = root.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: text)
        #expect(try SourceImageFormat.usablePath(for: text.path, tempPrefix: "t", directory: root) == nil)
    }
}
