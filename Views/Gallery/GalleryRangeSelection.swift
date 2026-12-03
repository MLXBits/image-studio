import Foundation

/// One ⇧-click range: the selection it extended (`base`) and what it produced
/// (`result`). Kept so the next ⇧-click from the same anchor replaces the range
/// instead of adding to it, as Finder does.
struct GalleryRangeSelection: Equatable {
    /// Extends `selection` from `anchorId` to `targetId` over `order`, the ids of
    /// the grid's visible cells in grid order. Images in collapsed or filtered
    /// boards are not in `order`, so a range never selects what can't be seen.
    ///
    /// `previous` is the last range. Its base is reused only when the anchor is
    /// the same and nothing changed the selection since (a ⌘-click starts a new
    /// base). Nil when the anchor or the target isn't visible.
    static func extend(
        selection: Set<UUID>, anchorId: UUID, targetId: UUID, order: [UUID], previous: Self?
    ) -> Self? {
        guard let anchorIdx = order.firstIndex(of: anchorId),
              let targetIdx = order.firstIndex(of: targetId) else { return nil }
        let base = if let previous, previous.anchorId == anchorId, previous.result == selection {
            previous.base
        } else {
            selection
        }
        let range = order[min(anchorIdx, targetIdx) ... max(anchorIdx, targetIdx)]
        return Self(anchorId: anchorId, targetId: targetId, base: base, result: base.union(range))
    }

    var anchorId: UUID
    /// The range's far end, where ⇧ and an arrow move from next.
    var targetId: UUID
    var base: Set<UUID>
    var result: Set<UUID>
}
