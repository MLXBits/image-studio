import Foundation

/// One remembered prompt. Recorded when a job is queued (Flux and Krea 2),
/// deduplicated on exact trimmed text; re-use bumps ``lastUsedAt`` and
/// ``useCount`` instead of inserting a duplicate. Pinned entries survive the
/// history cap.
struct PromptHistoryEntry: Codable, Equatable, Identifiable {
    var id: UUID = .init()
    var prompt: String
    var lastUsedAt: Date
    var useCount: Int = 1
    var pinned: Bool = false
}

extension PromptHistoryEntry {
    /// `history` with `removed` put back where they were (undo of a removal),
    /// keeping one entry per prompt. A prompt queued again since has a new entry:
    /// it folds into the one put back, which keeps its id so a Redo removes it.
    static func restoring(_ removed: [ListUndo.Removed<Self>], into history: [Self]) -> [Self] {
        var history = history
        let merged = removed.map { entry in
            var element = entry.element
            if let idx = history.firstIndex(where: { $0.prompt == element.prompt && $0.id != element.id }) {
                let since = history.remove(at: idx)
                element.useCount += since.useCount
                element.pinned = element.pinned || since.pinned
                element.lastUsedAt = max(element.lastUsedAt, since.lastUsedAt)
            }
            return ListUndo.Removed(index: entry.index, element: element)
        }
        return ListUndo.reinserting(merged, into: history)
    }
}
