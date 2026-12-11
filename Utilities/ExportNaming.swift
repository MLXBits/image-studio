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

    /// "red fox in snow – 2026-12-11 10.15": the prompt's first words (at most
    /// 8, at most 60 characters), safe in a file name, then the date. The
    /// `fallback` stands in for an empty or missing prompt.
    static func baseName(prompt: String?, date: Date, fallback: String) -> String {
        var cleaned = ""
        for scalar in (prompt ?? "").unicodeScalars {
            if scalar == "/" || scalar == ":" {
                cleaned.unicodeScalars.append(" ")
            } else if !CharacterSet.controlCharacters.contains(scalar), scalar != "\n", scalar != "\r", scalar != "\t" {
                cleaned.unicodeScalars.append(scalar)
            } else {
                cleaned.unicodeScalars.append(" ")
            }
        }
        var taken: [Substring] = []
        var length = 0
        for word in cleaned.split(whereSeparator: \.isWhitespace) {
            let next = length + (taken.isEmpty ? 0 : 1) + word.count
            if taken.count == maxWords || next > maxCharacters {
                break
            }
            taken.append(word)
            length = next
        }
        let head = taken.isEmpty ? fallback : taken.joined(separator: " ")
        return "\(head) – \(stamp(date))"
    }

    /// `bases` as file names with `ext`, numbering repeats (" 2", " 3") and
    /// skipping names in `existing` (compared as given, with the extension).
    static func uniqueNames(_ bases: [String], ext: String, existing: Set<String>) -> [String] {
        var used = Set(existing.map { $0.lowercased() })
        return bases.map { base in
            var name = "\(base).\(ext)"
            var counter = 1
            while used.contains(name.lowercased()) {
                counter += 1
                name = "\(base) \(counter).\(ext)"
            }
            used.insert(name.lowercased())
            return name
        }
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: date)
    }
}
