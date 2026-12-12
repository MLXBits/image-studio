import AppKit
import ImageIO
@testable import MLXBits_Image_Studio
import Testing

/// JPEG and HEIC go through ImageIO rather than the PNG chunk editor.
extension ImageMetadataWriterTests {
    private static let caption = "iptc secret"

    /// A 4×4 `type` image carrying an IPTC caption and, optionally, an EXIF comment.
    private func seeded(_ name: String, _ type: String, exifComment: String? = nil) throws -> String {
        let url = root.appendingPathComponent(name)
        var properties: [CFString: Any] = [
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: Self.caption],
        ]
        if let exifComment {
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifUserComment: exifComment]
        }
        try TestImages.write(TestImages.bitmap(), to: url, type: type, properties: properties)
        #expect(iptcCaption(url.path) == Self.caption)
        return url.path
    }

    private func iptcCaption(_ path: String) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let iptc = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any] else { return nil }
        return iptc[kCGImagePropertyIPTCCaptionAbstract] as? String
    }

    private func holds(_ text: String, _ path: String) throws -> Bool {
        try bytes(path).range(of: Data(text.utf8)) != nil
    }

    /// ImageIO carries a JPEG's IPTC block (Photoshop APP13) through a copy that
    /// adds XMP, so the writer strips first and adds second.
    @Test func jpegIPTCIsGoneAfterEmbedAndClean() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try seeded("a.jpg", "public.jpeg", exifComment: "exif secret")

        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
        #expect(iptcCaption(path) == nil)
        #expect(try !holds(Self.caption, path))
        #expect(try !holds("exif secret", path))
        #expect(userComment(path)?.contains("fox") == true)

        #expect(ImageMetadataWriter.clean(at: path))
        #expect(iptcCaption(path) == nil)
        #expect(try !holds(Self.caption, path))
        #expect(try !holds("fox", path))
        #expect(sourceType(path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
    }

    /// A HEIC takes the block and loses its IPTC, but ImageIO cannot take EXIF
    /// out of one: a clean that would leave the prompt behind fails and changes
    /// nothing.
    @Test func heicEmbedsButRefusesACleanItCannotFinish() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try seeded("a.heic", "public.heic")

        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
        #expect(iptcCaption(path) == nil)
        #expect(try !holds(Self.caption, path))
        #expect(userComment(path)?.contains("fox") == true)
        #expect(sourceType(path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
        let embedded = try bytes(path)

        #expect(!ImageMetadataWriter.clean(at: path))

        #expect(try bytes(path) == embedded)
    }

    /// XML 1.0 cannot hold a C0 control or U+FFFF: both are dropped from the
    /// packet (U+FFFF reaches it as a JSON escape on this path), so it still parses.
    @Test func jpegPacketDropsXMLForbiddenCharacters() throws {
        defer { try? fm.removeItem(at: root) }
        let path = try image("a.jpg", .jpeg)

        #expect(ImageMetadataWriter.embed(block("a fox\u{1}\u{FFFF}"), at: path))

        #expect(sourceType(path) == DigitalSourceType.trainedAlgorithmicMedia.uri)
        let comment = try #require(userComment(path))
        #expect(comment.contains("a fox"))
        #expect(!comment.unicodeScalars.contains("\u{1}"))
        #expect(comment.contains(#"\uffff"#))
    }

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

    /// A PNG keeps its orientation in the `eXIf` chunk the rewrite replaces.
    @Test(arguments: [("rotated.jpg", "public.jpeg"), ("rotated.png", "public.png")])
    func cleanAndEmbedKeepTheOrientation(name: String, type: String) throws {
        defer { try? fm.removeItem(at: root) }
        let url = root.appendingPathComponent(name)
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 51.0, kCGImagePropertyGPSLatitudeRef: "N"]
        try TestImages.write(TestImages.bitmap(height: 2), to: url, type: type, properties: [
            kCGImagePropertyOrientation: 6, kCGImagePropertyGPSDictionary: gps,
        ])
        func properties() throws -> [CFString: Any] {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        }
        #expect(try properties()[kCGImagePropertyOrientation] as? Int == 6)

        #expect(ImageMetadataWriter.clean(at: url.path))
        #expect(try properties()[kCGImagePropertyOrientation] as? Int == 6)
        #expect(try properties()[kCGImagePropertyGPSDictionary] == nil)

        #expect(ImageMetadataWriter.embed(block("a fox"), at: url.path))
        #expect(try properties()[kCGImagePropertyOrientation] as? Int == 6)
        #expect(userComment(url.path)?.contains("a fox") == true)
    }

    /// A TIFF can hold text on any page: a clean that leaves page two's caption
    /// fails, and one that succeeds has removed it.
    @Test func aTwoPageTIFFCleanLeavesNoTextFromPageTwo() throws {
        defer { try? fm.removeItem(at: root) }
        let url = root.appendingPathComponent("pages.tiff")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let image = try #require(TestImages.bitmap().cgImage)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 2, nil))
        CGImageDestinationAddImage(destination, image, nil)
        let secret = "page two secret caption"
        let page2: [CFString: Any] = [kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: secret]]
        CGImageDestinationAddImage(destination, image, page2 as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let before = try bytes(url.path)

        if ImageMetadataWriter.clean(at: url.path) {
            #expect(try !holds(secret, url.path))
            // Dropping page two would also lose its caption: both pages must survive.
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 2)
        } else {
            #expect(try bytes(url.path) == before)
        }
    }

    /// The rewrite's temporary file isn't named after the image, so a name
    /// near the 255-byte limit still works.
    @Test func aNameNearTheLimitCanBeRewritten() throws {
        defer { try? fm.removeItem(at: root) }
        let name = String(repeating: "a", count: 250) + ".jpg"
        let path = try TestImages.write(name, in: root, .jpeg)

        #expect(ImageMetadataWriter.embed(block("a fox"), at: path))
        #expect(ImageMetadataWriter.clean(at: path))
        #expect(try fm.contentsOfDirectory(atPath: root.path) == [name])
    }
}
