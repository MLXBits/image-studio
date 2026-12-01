import Foundation

/// What an edit does with one layout element. Generate ignores it.
nonisolated enum Flux3EditAction: String, Codable, CaseIterable {
    case new, remove, move, keep
}

/// One FLUX 3 layout box: a tag the caption cites, a description, and a `[top, left, bottom, right]`
/// box on the 0 to 1000 grid.
nonisolated struct Flux3LayoutElement: Codable, Identifiable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case tag, desc, text, action, bbox, sourceBBox
    }

    var id = UUID()
    var tag: String
    var desc: String
    var text: String?
    /// `nil` in Generate.
    var action: Flux3EditAction?
    /// The final position. For Remove, the removed element's box.
    var bbox: [Int]
    /// Move only: the old position.
    var sourceBBox: [Int]?
}

/// Builds the JSON layout table BFL's FLUX 3 reads after the prompt. The format matches Python's
/// `json.dumps(rows, ensure_ascii=False)`.
nonisolated enum Flux3Layout {
    /// What the create form holds when Add is pressed.
    nonisolated struct Draft {
        var desc: String
        var text = ""
        var tag = ""
        /// Nil in Generate.
        var action: Flux3EditAction?
    }

    static let firstReference = "ref_image_0"

    private static let gridMax = BBoxGrid.max
    private static let copyOffset = 80

    /// The caption trimmed at the end, then the table after one space. A layout with no valid row
    /// leaves the caption untouched.
    static func prompt(caption: String, elements: [Flux3LayoutElement], isEdit: Bool) -> String {
        let rows = elements.compactMap { row(for: $0, isEdit: isEdit) }
        guard !rows.isEmpty else { return caption }
        var trimmed = caption
        while let last = trimmed.last, last.isWhitespace {
            trimmed.removeLast()
        }
        return trimmed + " [" + rows.joined(separator: ", ") + "]"
    }

    static func normalizedTag(_ raw: String, among others: [String]) -> String {
        var slug = ""
        var pendingSeparator = false
        for scalar in raw.lowercased().unicodeScalars {
            let ok = (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "_"
            if ok {
                if pendingSeparator, !slug.isEmpty {
                    slug.append("_")
                }
                pendingSeparator = false
                slug.unicodeScalars.append(scalar)
            } else {
                pendingSeparator = true
            }
        }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if slug.isEmpty {
            slug = "obj"
        }
        // A tag is a name plus a number, so a name made only of digits (and the underscores
        // between them) gets the default one. The trim above keeps it from being all underscores.
        let suffix = slug.range(of: #"_\d+$"#, options: .regularExpression)
        let name = suffix.map { String(slug[..<$0.lowerBound]) } ?? slug
        if name.allSatisfy({ $0.isNumber || $0 == "_" }) {
            slug = "obj_" + slug
        }

        // A suffix too long for an `Int` stays part of the name, so the tag gets `_1` after it.
        var base = slug
        var number = 1
        var written: String?
        if let range = slug.range(of: #"_\d+$"#, options: .regularExpression),
           let parsed = Int(slug[range].dropFirst()) {
            base = String(slug[..<range.lowerBound])
            number = parsed
            written = slug
        }
        if let written, !others.contains(written) {
            return written
        }
        if written != nil {
            number = following(number)
        }
        while others.contains("\(base)_\(number)") {
            number = following(number)
        }
        return "\(base)_\(number)"
    }

    /// The next number in the uniqueness search. After `Int.max` the search starts again at 1.
    private static func following(_ number: Int) -> Int {
        number == .max ? 1 : number + 1
    }

    static func nextTag(in elements: [Flux3LayoutElement]) -> String {
        let used = Set(elements.map(\.tag))
        var number = 1
        while used.contains("obj_\(number)") {
            number += 1
        }
        return "obj_\(number)"
    }

    /// The element the create form adds. An empty tag takes the next free `obj_N`; any tag is normalized
    /// against the existing ones. Text is trimmed, and empty text is nil. A Move is drawn where the element
    /// is now: it starts as a Keep at `bbox`, which then becomes its source box.
    static func newElement(from draft: Draft, bbox: [Int], existing: [Flux3LayoutElement]) -> Flux3LayoutElement {
        let rawTag = draft.tag.trimmingCharacters(in: .whitespaces)
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let element = Flux3LayoutElement(
            tag: normalizedTag(rawTag.isEmpty ? nextTag(in: existing) : rawTag, among: existing.map(\.tag)),
            desc: draft.desc,
            text: text.isEmpty ? nil : text,
            action: draft.action == .move ? .keep : draft.action,
            bbox: bbox
        )
        return draft.action == .move ? changingAction(of: element, to: .move) : element
    }

    static func citesTag(_ tag: String, in caption: String) -> Bool {
        caption.contains("<\(tag)>")
    }

    /// The caption with `<tag>` added at the end, after one space. A caption that is empty or already ends
    /// in white space gets no extra space.
    static func appendingCitation(of tag: String, to caption: String) -> String {
        let citation = "<\(tag)>"
        guard let last = caption.last, !last.isWhitespace else { return caption + citation }
        return caption + " " + citation
    }

    /// The caption with every `<old>` citation changed to `<new>`. Only the exact bracketed token changes:
    /// `<old_2>` and a bare `old` stay as they are.
    static func renamingCitation(in caption: String, from old: String, to new: String) -> String {
        guard old != new else { return caption }
        return caption.replacingOccurrences(of: "<\(old)>", with: "<\(new)>")
    }

    static func changingAction(of element: Flux3LayoutElement, to action: Flux3EditAction) -> Flux3LayoutElement {
        guard element.action != action else { return element }
        var result = element
        result.action = action
        switch action {
        case .move:
            result.sourceBBox = element.bbox
            result.bbox = movedCopyBox(of: element.bbox)
        case .keep, .remove:
            // Only a Move's source is where the element really is.
            if element.action == .move, let source = element.sourceBBox {
                result.bbox = source
            }
            result.sourceBBox = nil
        case .new:
            result.sourceBBox = nil
        }
        return result
    }

    /// A box nudged diagonally so a Move starts visibly apart from its source. Each axis shifts down
    /// and right, or back up and left when that would leave the grid; an axis with no room stays put.
    static func movedCopyBox(of bbox: [Int]) -> [Int] {
        guard bbox.count == 4 else { return bbox }
        func shifted(_ low: Int, _ high: Int) -> (Int, Int) {
            if high + copyOffset <= gridMax {
                return (low + copyOffset, high + copyOffset)
            }
            if low - copyOffset >= 0 {
                return (low - copyOffset, high - copyOffset)
            }
            return (low, high)
        }
        let (y1, y2) = shifted(bbox[0], bbox[2])
        let (x1, x2) = shifted(bbox[1], bbox[3])
        return [y1, x1, y2, x2]
    }

    // MARK: - Row building

    /// The elements the prompt sends: each one with a valid box and, for an Edit Move, a valid source box.
    /// The form restores only these, so the canvas never holds a box the serializer drops unseen.
    static func sendable(_ elements: [Flux3LayoutElement], isEdit: Bool) -> [Flux3LayoutElement] {
        elements.filter { isSendable($0, isEdit: isEdit) }
    }

    private static func isSendable(_ element: Flux3LayoutElement, isEdit: Bool) -> Bool {
        guard BBoxGrid.isValid(element.bbox) else { return false }
        guard isEdit, element.action == .move else { return true }
        return element.sourceBBox.map { BBoxGrid.isValid($0) } ?? false
    }

    private static func row(for element: Flux3LayoutElement, isEdit: Bool) -> String? {
        guard isSendable(element, isEdit: isEdit) else { return nil }
        let id = "\"id\": \(quoted(element.tag))"
        let desc = "\"desc\": \(quoted(description(of: element)))"
        guard isEdit else {
            return "{\(id), \"bbox\": \(list(element.bbox)), \(desc)}"
        }
        let from: String, src: String, tgt: String
        switch element.action ?? .new {
        case .new:
            (from, src, tgt) = ("null", "null", list(element.bbox))
        case .remove:
            (from, src, tgt) = (quoted(firstReference), list(element.bbox), "null")
        case .move:
            // `isSendable` checked the source.
            guard let source = element.sourceBBox else { return nil }
            (from, src, tgt) = (quoted(firstReference), list(source), list(element.bbox))
        case .keep:
            (from, src, tgt) = (quoted(firstReference), list(element.bbox), list(element.bbox))
        }
        return "{\(id), \"from\": \(from), \"src_bbox\": \(src), \"tgt_bbox\": \(tgt), \(desc)}"
    }

    private static func description(of element: Flux3LayoutElement) -> String {
        let text = element.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return element.desc }
        return "\(element.desc) \"\(text)\"".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func list(_ values: [Int]) -> String {
        "[" + values.map(String.init).joined(separator: ", ") + "]"
    }

    /// Escapes like Python's `json.dumps(ensure_ascii=False)`: quotes, backslashes and control
    /// characters only.
    private static func quoted(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\u{00}" ... "\u{1F}":
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}
