/// Which gallery images the full-size viewer pages through and Compare cycles:
/// the images on screen beside the current one, so the arrows never leave them.
enum GalleryCull {
    /// The images the gallery shows with `item`: its board, in the active family,
    /// in the gallery's sort order.
    static func siblings(
        of item: GalleryItem, in items: [GalleryItem], family: ModelFamily, order: GallerySort = .newest
    ) -> [GalleryItem] {
        let shown = items.filter { $0.board == item.board && $0.modelFamily == family }
        // The store keeps newest first, so the default order needs no sort.
        return order == .newest ? shown : GallerySearch.sorted(shown, by: order)
    }

    /// The sibling `delta` places from `item`, kept at the ends; nil when that is
    /// `item` itself, or `item` is not among the shown images.
    static func step(
        from item: GalleryItem, by delta: Int, in items: [GalleryItem], family: ModelFamily, order: GallerySort = .newest
    ) -> GalleryItem? {
        let shown = siblings(of: item, in: items, family: family, order: order)
        guard let index = shown.firstIndex(where: { $0.id == item.id }) else { return nil }
        let next = max(0, min(shown.count - 1, index + delta))
        return next == index ? nil : shown[next]
    }

    /// Whether the viewer's previous and next arrows have an image to go to.
    static func edges(
        of item: GalleryItem, in items: [GalleryItem], family: ModelFamily, order: GallerySort = .newest
    ) -> (hasPrev: Bool, hasNext: Bool) {
        let shown = siblings(of: item, in: items, family: family, order: order)
        guard let index = shown.firstIndex(where: { $0.id == item.id }) else { return (false, false) }
        return (index > 0, index < shown.count - 1)
    }

    /// The gallery image the viewer shows, found by its file: what the viewer's
    /// flag and rating act on. Nil when the viewer shows an image the gallery
    /// doesn't hold, such as a queue job's.
    static func shownItem(at path: String?, in items: [GalleryItem]) -> GalleryItem? {
        guard let path else { return nil }
        return items.first { $0.path == path }
    }

    /// The flag after a flag key: pressing the image's own flag again clears it.
    static func toggled(_ current: PickFlag?, pressing flag: PickFlag?) -> PickFlag? {
        current == flag ? nil : flag
    }
}

extension ComparePair {
    /// The select and the candidate change places.
    var swapped: ComparePair {
        ComparePair(selectId: candidateId, candidateId: selectId)
    }

    /// The pair with the candidate moved `delta` places through `siblings`,
    /// wrapping, and passing over the select. Nil when nothing else is there.
    func cyclingCandidate(by delta: Int, through siblings: [GalleryItem]) -> ComparePair? {
        let others = siblings.filter { $0.id != selectId }
        guard !others.isEmpty else { return nil }
        // A candidate from another folder enters this one at its first image going
        // forward, or its last going back.
        guard let current = others.firstIndex(where: { $0.id == candidateId }) else {
            return ComparePair(selectId: selectId, candidateId: others[delta > 0 ? 0 : others.count - 1].id)
        }
        let next = ((current + delta) % others.count + others.count) % others.count
        return ComparePair(selectId: selectId, candidateId: others[next].id)
    }
}
