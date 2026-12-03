import Foundation

/// Where ⇧ and an arrow move the end of a range in the gallery grid. Plain arrows
/// are NSCollectionView's own; a range needs the same moves from its far end,
/// which the collection view doesn't track.
nonisolated enum GalleryGridNavigation {
    enum Direction {
        case left, right, up, down
    }

    /// The cell `direction` moves to from `origin`, or nil at an edge. ← and →
    /// step through the cell's board and stop at its ends, as plain arrows do.
    /// ↑ and ↓ go to the nearest row above or below, across boards, and to the
    /// cell there nearest in column. `cells` are the visible cells' frames in a
    /// flipped view (y grows downward).
    static func neighbor(
        of origin: IndexPath, _ direction: Direction, cells: [(path: IndexPath, frame: CGRect)]
    ) -> IndexPath? {
        switch direction {
        case .left, .right:
            let target = IndexPath(item: origin.item + (direction == .left ? -1 : 1), section: origin.section)
            return cells.contains { $0.path == target } ? target : nil
        case .up, .down:
            guard let from = cells.first(where: { $0.path == origin })?.frame else { return nil }
            let down = direction == .down
            let edge = { (frame: CGRect) in down ? frame.minY : frame.maxY }
            let beyond = cells.filter { down ? $0.frame.minY >= from.maxY - 0.5 : $0.frame.maxY <= from.minY + 0.5 }
            guard let rowEdge = down ? beyond.map({ edge($0.frame) }).min() : beyond.map({ edge($0.frame) }).max()
            else { return nil }
            let row = beyond.filter { abs(edge($0.frame) - rowEdge) < 0.5 }
            return row.min { abs($0.frame.midX - from.midX) < abs($1.frame.midX - from.midX) }?.path
        }
    }
}
