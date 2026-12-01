import SwiftUI

// MARK: - Flux3LayoutElement + BBoxCanvasElement

/// A FLUX 3 layout box on the bbox canvas. It stores `sourceBBox` itself, so a
/// Move element shows and edits the box it moves from.
extension Flux3LayoutElement: @MainActor BBoxCanvasElement {
    /// The tag as the caption cites it (`<tag>`), then the quoted text when the
    /// element has some.
    var canvasLabel: String {
        guard let text = trimmedText else { return "<\(tag)>" }
        return "<\(tag)> \"\(text)\""
    }

    /// The edit action's colour; without an action, text or object.
    var canvasTint: BBoxTint {
        switch action {
        case .new: .new
        case .remove: .remove
        case .move: .move
        case .keep: .keep
        case nil: trimmedText == nil ? .object : .text
        }
    }

    var isStruckThrough: Bool {
        action == .remove
    }

    /// The text as the layout table writes it: trimmed, and nil when empty.
    private var trimmedText: String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
