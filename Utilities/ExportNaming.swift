import Foundation
import UniformTypeIdentifiers

/// The formats Image ▸ Export… writes.
nonisolated enum ExportFormat: String, CaseIterable, Identifiable {
    case png, jpeg, heic

    var id: String {
        rawValue
    }

    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }

    var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        }
    }
}

/// File names for exported images: the prompt's first words and the date.
nonisolated enum ExportNaming {
    static let maxCharacters = 60
    static let maxWords = 8
    /// The longest file name APFS, HFS+ and most other volumes take, in UTF-8 bytes.
    static let maxNameBytes = 255
    private static let imageExtensions: Set = ["png", "jpg", "jpeg", "heic"]
    /// Characters FAT, exFAT and SMB volumes refuse in a name, with `/` and `:`.
    private static let refused: Set<Unicode.Scalar> = ["/", ":", "\"", "?", "*", "<", ">", "|", "\\"]
    private static let separator = " – "

    /// "red fox in snow – 2026-12-11 10.15": the prompt's first words (at most
    /// 8, at most 60 characters), safe in a file name on any volume, then the
    /// date. The `fallback` (made safe the same way) stands in for an empty or
    /// missing prompt. Make the file name with ``fileName(_:counter:ext:)``,
    /// which keeps it in 255 bytes.
    static func baseName(prompt: String?, date: Date, fallback: String) -> String {
        let cleaned = safe(prompt ?? "")
        var taken: [Substring] = []
        var length = 0
        for word in cleaned.split(whereSeparator: \.isWhitespace) {
            if taken.isEmpty, word.count > maxCharacters {
                taken.append(word.prefix(maxCharacters))
                break
            }
            let next = length + (taken.isEmpty ? 0 : 1) + word.count
            if taken.count == maxWords || next > maxCharacters {
                break
            }
            taken.append(word)
            length = next
        }
        let safeFallback = safe(fallback).trimmingCharacters(in: .whitespaces)
        let unnamed = String(localized: "Image", comment: "Export: file name for an image whose own name is unusable")
        let head = taken.isEmpty ? (safeFallback.isEmpty ? unnamed : safeFallback) : taken.joined(separator: " ")
        return "\(head)\(separator)\(stamp(date))"
    }

    /// `text` with the characters other volumes refuse, and control characters,
    /// as spaces, and no leading dot or space: a leading dot makes a hidden file.
    private static func safe(_ text: String) -> String {
        var cleaned = ""
        for scalar in text.unicodeScalars {
            let unsafe = refused.contains(scalar) || CharacterSet.controlCharacters.contains(scalar)
            cleaned.unicodeScalars.append(unsafe ? " " : scalar)
        }
        return String(cleaned.drop { $0 == "." || $0.isWhitespace })
    }

    /// `base`, a " 2"-style number when `counter` is above 1, and `ext`, in at
    /// most ``maxNameBytes`` UTF-8 bytes: the words before the date give way a
    /// whole character at a time, so the date, number and extension stay. A
    /// name with no date (one typed in the save panel) gives way as a whole.
    static func fileName(_ base: String, counter: Int = 1, ext: String) -> String {
        let tail = (counter > 1 ? " \(counter)" : "") + ".\(ext)"
        let cut = base.range(of: separator, options: .backwards).flatMap { found in
            base[found.upperBound...].wholeMatch(of: /\d{4}-\d{2}-\d{2} \d{2}\.\d{2}/) == nil ? nil : found.lowerBound
        } ?? base.endIndex
        var head = Substring(base[..<cut])
        let stamp = base[cut...]
        while !head.isEmpty, head.utf8.count + stamp.utf8.count + tail.utf8.count > maxNameBytes {
            head.removeLast()
        }
        while head.last?.isWhitespace == true {
            head.removeLast()
        }
        return "\(head)\(stamp)\(tail)"
    }

    /// `bases` as file names with `ext`, numbering repeats (" 2", " 3") and
    /// skipping names in `existing` (compared as given, with the extension).
    static func uniqueNames(_ bases: [String], ext: String, existing: Set<String>) -> [String] {
        var used = Set(existing.map { $0.lowercased() })
        return bases.map { base in
            var name = fileName(base, ext: ext)
            var counter = 1
            while used.contains(name.lowercased()) {
                counter += 1
                name = fileName(base, counter: counter, ext: ext)
            }
            used.insert(name.lowercased())
            return name
        }
    }

    /// `name` with the image extension it ends in replaced by `ext`; any other
    /// ending ("v1.2") is part of the name, so `ext` is appended.
    static func name(_ name: String, withExtension ext: String) -> String {
        let nsName = name as NSString
        guard imageExtensions.contains(nsName.pathExtension.lowercased()) else { return fileName(name, ext: ext) }
        return fileName(nsName.deletingPathExtension, ext: ext)
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: date)
    }
}
