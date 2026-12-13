import Foundation

/// The gallery's thumbnail sizes: View ▸ Larger and Smaller Thumbnails (⌘+, ⌘−) and
/// a pinch step through them (HIG-W6-19). A size is the smallest a cell may be; the
/// columns then stretch to fill the pane.
nonisolated enum GalleryThumbnailSize {
    static let steps: [Double] = [64, 96, 128, 192, 256]
    static let standard = 64.0

    static func larger(than size: Double) -> Double {
        steps[min(nearestStep(to: size) + 1, steps.count - 1)]
    }

    static func smaller(than size: Double) -> Double {
        steps[max(nearestStep(to: size) - 1, 0)]
    }

    /// The index of the step closest to `size`, so a stored value off the steps
    /// (an older build's, or a hand edit) still moves one step at a time.
    private static func nearestStep(to size: Double) -> Int {
        steps.indices.min { abs(steps[$0] - size) < abs(steps[$1] - size) } ?? 0
    }
}

/// The items to insert and delete to take the grid from one set of sections to the
/// next, so new and removed images animate in place instead of the grid reloading.
nonisolated enum GalleryGridDiff {
    struct Changes: Equatable {
        var deletes: Set<IndexPath> = []
        var inserts: Set<IndexPath> = []
    }

    /// More changes than this reload instead: a filter, a search or a model switch
    /// swaps most of the grid, and animating every cell would churn it.
    static let largestAnimated = 24

    /// Nil when only a reload will do: the folders differ in number or order, items
    /// both sides keep changed their order (a re-sort), or the change is large.
    static func changes(from old: [(board: String, ids: [UUID])], to new: [(board: String, ids: [UUID])]) -> Changes? {
        guard old.map(\.board) == new.map(\.board) else { return nil }
        var changes = Changes()
        for (section, (before, after)) in zip(old, new).enumerated() {
            let kept = Set(before.ids).intersection(after.ids)
            guard before.ids.filter({ kept.contains($0) }) == after.ids.filter({ kept.contains($0) }) else { return nil }
            for (item, id) in before.ids.enumerated() where !kept.contains(id) {
                changes.deletes.insert(IndexPath(item: item, section: section))
            }
            for (item, id) in after.ids.enumerated() where !kept.contains(id) {
                changes.inserts.insert(IndexPath(item: item, section: section))
            }
        }
        return changes.deletes.count + changes.inserts.count > largestAnimated ? nil : changes
    }
}
