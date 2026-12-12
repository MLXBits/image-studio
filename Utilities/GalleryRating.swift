import Foundation
import os

/// Lightroom-style pick/reject verdict for a gallery image. A missing value means
/// "unflagged". Persisted per file as an extended attribute (see ``GalleryCulling``)
/// so it is model-agnostic (works for images without a sidecar), travels with the
/// file on in-app board moves, and never mutates the file's modification date.
enum PickFlag: String, Equatable {
    case pick
    case reject
}

/// Filter option for the gallery's flag axis.
enum FlagFilter: String, CaseIterable, Identifiable {
    case all
    case picks
    case rejects
    case unflagged

    var id: String {
        rawValue
    }

    var label: String {
        switch self {
        case .all: "All"
        case .picks: "Picks"
        case .rejects: "Rejects"
        case .unflagged: "Unflagged"
        }
    }

    var systemImage: String {
        switch self {
        case .all: "flag.slash"
        case .picks: "flag.fill"
        case .rejects: "xmark.bin"
        case .unflagged: "flag"
        }
    }
}

/// Reads and writes pick/reject flags and 0–5 star ratings as extended attributes
/// on the image file itself. All operations are `nonisolated` so they can run inside
/// the detached gallery scan. Writing an xattr does not touch the file's contents or
/// modification date, so gallery ordering is unaffected.
nonisolated enum GalleryCulling {
    static let flagAttr = "com.mlxbits.imagestudio.flag"
    static let ratingAttr = "com.mlxbits.imagestudio.rating"
    private static let logger = Logger(subsystem: "com.mlxbits.image-studio", category: "GalleryRating")

    nonisolated static func readFlag(path: String) -> PickFlag? {
        readXattr(flagAttr, path: path).flatMap(PickFlag.init(rawValue:))
    }

    nonisolated static func readRating(path: String) -> Int {
        guard let raw = readXattr(ratingAttr, path: path), let value = Int(raw) else { return 0 }
        return min(5, max(0, value))
    }

    /// Returns `false` (and logs) when the attribute could not be written; call sites may ignore it.
    /// Waits for a metadata rewrite of the file to finish (``ImageFileLock``), so the swap can't drop it.
    @discardableResult
    nonisolated static func writeFlag(_ flag: PickFlag?, path: String) -> Bool {
        let value = flag?.rawValue
        return ImageFileLock.withLock(path: path) {
            if let value {
                writeXattr(flagAttr, value: value, path: path)
            } else {
                removeXattr(flagAttr, path: path)
            }
        }
    }

    /// Returns `false` (and logs) when the attribute could not be written; call sites may ignore it.
    /// Waits for a metadata rewrite of the file to finish (``ImageFileLock``), so the swap can't drop it.
    @discardableResult
    nonisolated static func writeRating(_ rating: Int, path: String) -> Bool {
        let clamped = min(5, max(0, rating))
        return ImageFileLock.withLock(path: path) {
            clamped == 0
                ? removeXattr(ratingAttr, path: path)
                : writeXattr(ratingAttr, value: String(clamped), path: path)
        }
    }

    // MARK: - xattr primitives

    nonisolated private static func readXattr(_ name: String, path: String) -> String? {
        let length = getxattr(path, name, nil, 0, 0, 0)
        guard length > 0 else { return nil }
        var data = Data(count: length)
        let read = data.withUnsafeMutableBytes { buffer in
            getxattr(path, name, buffer.baseAddress, length, 0, 0)
        }
        guard read >= 0 else { return nil }
        return String(data: data.prefix(read), encoding: .utf8)
    }

    nonisolated private static func writeXattr(_ name: String, value: String, path: String) -> Bool {
        let data = Data(value.utf8)
        let result = data.withUnsafeBytes { buffer in
            setxattr(path, name, buffer.baseAddress, data.count, 0, 0)
        }
        return report(result, action: "set", name: name, path: path)
    }

    /// A missing attribute (`ENOATTR`) already means "removed", so it counts as success.
    nonisolated private static func removeXattr(_ name: String, path: String) -> Bool {
        let result = removexattr(path, name, 0)
        if result == -1, errno == ENOATTR {
            return true
        }
        return report(result, action: "remove", name: name, path: path)
    }

    nonisolated private static func report(_ result: Int32, action: String, name: String, path: String) -> Bool {
        guard result == -1 else { return true }
        let code = errno
        logger.error("xattr \(action) \(name) failed for \(path): \(String(cString: strerror(code))) (errno \(code))")
        return false
    }
}
