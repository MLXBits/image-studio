import Foundation

/// One SF Symbol per concept (AGENTS.md › Icon buttons and hit targets › Symbol map;
/// HIG-W8-09). Reach for these instead of a symbol name, so the same action draws
/// the same glyph everywhere. The `legacy_symbol` lint rule rejects the old copy and
/// paste names and the fixed-direction arrows.
nonisolated enum Symbol {
    /// Moves to the Trash or removes for good.
    static let delete = "trash"
    /// Takes an item out of a list or set; the item itself survives.
    static let remove = "minus.circle"
    /// Empties a field or a well.
    static let clear = "xmark.circle.fill"
    /// Closes an overlay or panel.
    static let close = "xmark"
    /// Cancels a waiting or running job.
    static let cancelJob = "stop.circle"
    /// Runs a failed or cancelled job again.
    static let retry = "arrow.clockwise"
    /// Fetches a list again (models on a server or endpoint).
    static let refresh = "arrow.clockwise"
    /// Puts a value back to its default.
    static let reset = "arrow.uturn.backward"
    static let settings = "gearshape"
    static let generate = "wand.and.stars"
    static let support = "heart.fill"
    static let copy = "document.on.document"
    static let paste = "document.on.clipboard"
    /// Previous and next in reading order; both flip right to left.
    static let previous = "chevron.backward"
    static let next = "chevron.forward"
    /// A collapsed disclosure; it flips right to left. Expanded is `chevron.down`.
    static let collapsed = "chevron.forward"
    /// "This, then that": flips right to left.
    static let sequence = "arrow.forward"
}
