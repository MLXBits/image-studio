import Foundation

/// Takes elements out of a list and puts them back where they were, so a delete
/// from a list in settings can be undone.
nonisolated enum ListUndo {
    /// One element taken out of a list, and the index it had.
    struct Removed<Element> {
        let index: Int
        let element: Element
    }

    /// What a removal took. A Redo removes again and records the entries as they
    /// are then, so the next Undo puts back any edit made in between.
    final class Taken<Element> {
        var entries: [Removed<Element>] = []
    }

    /// The elements of `list` that `matches` picks, with their indices, in list order.
    static func removed<Element>(from list: [Element], where matches: (Element) -> Bool) -> [Removed<Element>] {
        list.enumerated().filter { matches($0.element) }.map { Removed(index: $0.offset, element: $0.element) }
    }

    /// `list` with `removed` put back at their old indices, in order, so each
    /// lands where it was when nothing else changed. An index past the end puts
    /// the element last. An element whose id is in the list already is skipped.
    static func reinserting<Element: Identifiable>(_ removed: [Removed<Element>], into list: [Element]) -> [Element] {
        var result = list
        for entry in removed where !result.contains(where: { $0.id == entry.element.id }) {
            result.insert(entry.element, at: min(entry.index, result.count))
        }
        return result
    }
}
