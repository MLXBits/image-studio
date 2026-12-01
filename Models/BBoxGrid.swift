import Foundation

/// The 0 to 1000 grid that Ideogram and FLUX 3 boxes share. A box is `[top, left, bottom, right]`.
nonisolated enum BBoxGrid {
    static let max = 1000

    /// Four values inside the grid, with bottom below top and right past left.
    static func isValid(_ bbox: [Int]) -> Bool {
        guard bbox.count == 4 else { return false }
        let y1 = bbox[0], x1 = bbox[1], y2 = bbox[2], x2 = bbox[3]
        return y1 >= 0 && x1 >= 0 && y2 <= max && x2 <= max && y2 > y1 && x2 > x1
    }
}
