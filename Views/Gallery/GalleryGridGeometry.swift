import Foundation
import Observation

/// The gallery's thumbnail sizes: View ▸ Zoom In and Zoom Out (⌘+, ⌘−) and a pinch
/// (HIG-W6-19). A size is the smallest a cell may be; the columns then stretch to fill
/// the grid. Each step is one column fewer or more at the grid's current width: fixed
/// sizes left neighbouring steps on the same column count in a narrow pane, so a press
/// could change nothing.
nonisolated enum GalleryThumbnailSize {
    static let smallest = 64.0
    static let standard = smallest
    static let leadingInset = 8.0
    static let trailingInset = 18.0
    static let spacing = 4.0

    /// The columns a grid `gridWidth` wide holds at thumbnail size `size`.
    static func columns(gridWidth: Double, size: Double) -> Int {
        let fit = floor((available(gridWidth) + spacing) / (max(size, smallest) + spacing))
        return max(1, Int(fit))
    }

    /// The width of a cell at thumbnail size `size`, the columns filling the grid.
    static func cellWidth(gridWidth: Double, size: Double) -> Double {
        cellWidth(gridWidth: gridWidth, columns: columns(gridWidth: gridWidth, size: size))
    }

    /// One column fewer; nil at one column.
    static func larger(than size: Double, gridWidth: Double) -> Double? {
        let now = columns(gridWidth: gridWidth, size: size)
        guard now > 1 else { return nil }
        return cellWidth(gridWidth: gridWidth, columns: now - 1)
    }

    /// One column more; nil when another would make the cells smaller than `smallest`.
    static func smaller(than size: Double, gridWidth: Double) -> Double? {
        let now = columns(gridWidth: gridWidth, size: size)
        guard now < columns(gridWidth: gridWidth, size: smallest) else { return nil }
        return cellWidth(gridWidth: gridWidth, columns: now + 1)
    }

    private static func available(_ gridWidth: Double) -> Double {
        max(0, gridWidth - leadingInset - trailingInset)
    }

    private static func cellWidth(gridWidth: Double, columns: Int) -> Double {
        floor((available(gridWidth) - Double(columns - 1) * spacing) / Double(columns))
    }
}

/// The grid's width, and whether a zoom step either way would change it, for
/// View ▸ Zoom In and Zoom Out. The grid writes the width on every resize frame, so
/// it is not observed; the two flags are, and change only at a column boundary.
@Observable final class GalleryGridZoom {
    @ObservationIgnored private(set) var gridWidth = 0.0
    private(set) var canZoomIn = false
    private(set) var canZoomOut = false
    /// The flags last queued: an earlier change can still be waiting to run, so a
    /// new one compares with this, not with the flags as they stand.
    @ObservationIgnored private var queued = (zoomIn: false, zoomOut: false)

    func update(gridWidth: Double, size: Double) {
        self.gridWidth = gridWidth
        let zoomIn = GalleryThumbnailSize.larger(than: size, gridWidth: gridWidth) != nil
        let zoomOut = GalleryThumbnailSize.smaller(than: size, gridWidth: gridWidth) != nil
        queue(zoomIn: zoomIn, zoomOut: zoomOut)
    }

    /// The grid has left the screen (the empty state took its place): neither step
    /// would show anything, so both are off until it is back and writes its width.
    func clear() {
        queue(zoomIn: false, zoomOut: false)
    }

    private func queue(zoomIn: Bool, zoomOut: Bool) {
        guard zoomIn != queued.zoomIn || zoomOut != queued.zoomOut else { return }
        queued = (zoomIn, zoomOut)
        // Called from AppKit layout and `updateNSView`, which can run inside a SwiftUI
        // update; the menu reads these, so they change after it.
        DispatchQueue.main.async { [self] in
            canZoomIn = zoomIn
            canZoomOut = zoomOut
        }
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
