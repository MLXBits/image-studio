import Foundation
import zlib

/// A PNG file as a list of chunks, for metadata edits that never touch the
/// pixels: every chunk the edit keeps is copied byte for byte, CRC included.
nonisolated enum PNGChunks {
    /// One chunk as it sits in the file.
    nonisolated struct Chunk: Equatable {
        /// The whole chunk: length, type, payload and CRC.
        let raw: Data

        /// The four-letter chunk type, such as `IDAT`.
        var type: String {
            String(bytes: raw.dropFirst(4).prefix(4), encoding: .ascii) ?? ""
        }

        /// The chunk's data, without its length, type and CRC.
        var payload: Data {
            raw.dropFirst(8).dropLast(4)
        }

        /// A text chunk's keyword (`tEXt`, `zTXt`, `iTXt`): the bytes before the
        /// first NUL. Nil for any other chunk.
        var keyword: String? {
            guard PNGChunks.textTypes.contains(type) else { return nil }
            return String(bytes: payload.prefix { $0 != 0 }, encoding: .isoLatin1)
        }
    }

    /// One TIFF directory entry. `value` is the 4-byte value field: the value
    /// itself when it fits, else the offset of the data.
    nonisolated private struct IFDEntry {
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        let value: Data

        init(tag: UInt16, type: UInt16, count: UInt32, value: Data) {
            self.tag = tag
            self.type = type
            self.count = count
            self.value = value
        }

        init(tag: UInt16, type: UInt16, count: UInt32, value: UInt32) {
            var bytes = Data()
            PNGChunks.appendLittleEndian(value, to: &bytes)
            self.init(tag: tag, type: type, count: count, value: bytes)
        }
    }

    static let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    static let textTypes: Set = ["tEXt", "zTXt", "iTXt"]
    /// Chunks that carry text or metadata: XMP, IPTC, EXIF, free text, and a
    /// C2PA manifest (`caBX`), which can hold the prompt too.
    static let metadataTypes = textTypes.union(["eXIf", "caBX"])
    /// The keyword of the `iTXt` chunk that holds an XMP packet.
    static let xmpKeyword = "XML:com.adobe.xmp"

    static func isPNG(_ data: Data) -> Bool {
        data.starts(with: signature)
    }

    /// The chunks from the signature through `IEND`. Nil when `data` is not a whole
    /// PNG: a wrong signature, a chunk that runs past the end, a type that is not
    /// four letters, or no `IEND`. Bytes after `IEND` are dropped.
    static func parse(_ data: Data) -> [Chunk]? {
        guard isPNG(data) else { return nil }
        var chunks: [Chunk] = []
        var index = data.startIndex + signature.count
        while index + 12 <= data.endIndex {
            let length = data[index ..< index + 4].reduce(0) { $0 << 8 | Int($1) }
            let end = index + 12 + length
            guard end <= data.endIndex else { return nil }
            let typeBytes = data[index + 4 ..< index + 8]
            guard typeBytes.allSatisfy({ (0x41 ... 0x5A).contains($0) || (0x61 ... 0x7A).contains($0) }) else {
                return nil
            }
            let chunk = Chunk(raw: data[index ..< end])
            chunks.append(chunk)
            if chunk.type == "IEND" {
                return chunks
            }
            index = end
        }
        return nil
    }

    static func assemble(_ chunks: [Chunk]) -> Data {
        chunks.reduce(into: signature) { $0.append($1.raw) }
    }

    /// `chunks` with `new` placed just before the first `IDAT`, where every reader
    /// looks for metadata.
    static func inserting(_ new: [Chunk], into chunks: [Chunk]) -> [Chunk] {
        var out = chunks
        let at = out.firstIndex { $0.type == "IDAT" } ?? max(out.count - 1, 0)
        out.insert(contentsOf: new, at: at)
        return out
    }

    static func make(type: String, payload: Data) -> Chunk {
        var raw = Data()
        appendBigEndian(UInt32(payload.count), to: &raw)
        let body = Data(type.utf8) + payload
        raw.append(body)
        let crc = body.withUnsafeBytes { buffer in
            crc32(0, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(buffer.count))
        }
        appendBigEndian(UInt32(crc), to: &raw)
        return Chunk(raw: raw)
    }

    /// An uncompressed `tEXt` chunk. PNG text is Latin-1; characters outside it
    /// become `?`.
    static func textChunk(keyword: String, text: String) -> Chunk {
        let latin1 = { (string: String) in string.data(using: .isoLatin1, allowLossyConversion: true) ?? Data() }
        return make(type: "tEXt", payload: latin1(keyword) + Data([0]) + latin1(text))
    }

    /// An uncompressed `iTXt` chunk holding an XMP packet, as Adobe's XMP spec
    /// places it in a PNG.
    static func xmpChunk(_ packet: String) -> Chunk {
        // keyword, NUL, compression flag 0, method 0, empty language tag and
        // translated keyword (each NUL-ended), then the UTF-8 text.
        make(type: "iTXt", payload: Data(xmpKeyword.utf8) + Data([0, 0, 0, 0, 0]) + Data(packet.utf8))
    }

    /// An `eXIf` chunk with the EXIF UserComment and the image's orientation,
    /// each when given. Orientation 1, the default, is left out. Nil when that
    /// leaves nothing to write.
    static func exifChunk(userComment: String?, orientation: Int? = nil) -> Chunk? {
        let orientation = orientation.flatMap { (2 ... 8).contains($0) ? $0 : nil }
        guard userComment != nil || orientation != nil else { return nil }
        return make(type: "eXIf", payload: exifPayload(userComment: userComment, orientation: orientation))
    }

    /// A little-endian TIFF block. IFD0 holds the Orientation (SHORT) when
    /// given, and a pointer to the Exif IFD when there is a comment. The Exif
    /// IFD holds ExifVersion 2.32 and UserComment (UNDEFINED), the comment
    /// encoded as mflux writes it: the `ASCII\0\0\0` character code, then the
    /// UTF-8 text.
    static func exifPayload(userComment: String?, orientation: Int?) -> Data {
        // Each IFD: a 2-byte count, 12 bytes an entry, a 4-byte next-IFD offset.
        let ifd0 = 8
        let ifd0Entries = (orientation == nil ? 0 : 1) + (userComment == nil ? 0 : 1)
        let exifIFD = ifd0 + 2 + 12 * ifd0Entries + 4
        var entries: [IFDEntry] = [] // sorted by tag
        if let orientation {
            entries.append(IFDEntry(tag: 0x0112, type: 3, count: 1, value: UInt32(orientation))) // inline
        }
        if userComment != nil {
            entries.append(IFDEntry(tag: 0x8769, type: 4, count: 1, value: UInt32(exifIFD))) // Exif IFD, LONG
        }
        var out = Data("II".utf8)
        appendLittleEndian(UInt16(42), to: &out)
        appendLittleEndian(UInt32(ifd0), to: &out)
        appendIFD(entries, to: &out)
        guard let userComment else { return out }
        let comment = Data("ASCII".utf8) + Data([0, 0, 0]) + Data(userComment.utf8)
        let commentOffset = exifIFD + 2 + 2 * 12 + 4
        appendIFD([ // sorted by tag
            IFDEntry(tag: 0x9000, type: 7, count: 4, value: Data("0232".utf8)), // ExifVersion, inline
            IFDEntry(tag: 0x9286, type: 7, count: UInt32(comment.count), value: UInt32(commentOffset)),
        ], to: &out)
        out.append(comment)
        return out
    }

    /// An IFD holding `entries`, with no next IFD.
    private static func appendIFD(_ entries: [IFDEntry], to out: inout Data) {
        appendLittleEndian(UInt16(entries.count), to: &out)
        for entry in entries {
            appendLittleEndian(entry.tag, to: &out)
            appendLittleEndian(entry.type, to: &out)
            appendLittleEndian(entry.count, to: &out)
            out.append(entry.value)
        }
        appendLittleEndian(UInt32(0), to: &out)
    }

    private static func appendLittleEndian(_ value: some FixedWidthInteger, to out: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) }
    }

    private static func appendBigEndian(_ value: UInt32, to out: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { out.append(contentsOf: $0) }
    }
}
