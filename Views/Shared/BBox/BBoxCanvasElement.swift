import SwiftUI

// MARK: - Tint

/// The colour family of a box on the canvas. `object` and `text` cycle through
/// shades by index (see `BBoxGeometry.boxColor(at:tint:)`); the edit tints are one
/// fixed colour each.
enum BBoxTint {
    case object, text, new, remove, move, keep
}

// MARK: - Hit testing

/// Which of an element's boxes a gesture acts on: the box it is placed in, or the
/// box it moves from.
enum BBoxPart: Equatable {
    case target, source

    /// The part a gesture acts on: the selected one, except that an element with
    /// no source box only has its target.
    static func active(selected: Self, hasSource: Bool) -> Self {
        selected == .source && hasSource ? .source : .target
    }
}

/// The element box under a point.
struct BBoxHit: Equatable {
    let id: UUID
    let part: BBoxPart
}

// MARK: - BBoxCanvasElement

/// An element the bbox canvas can draw, select, move and resize. Coordinates are
/// `[y_min, x_min, y_max, x_max]` in 0–1000 normalized space.
protocol BBoxCanvasElement: Identifiable where ID == UUID {
    var bbox: [Int] { get set }
    /// Written by the orientation anchor; shown as the label's second line.
    var desc: String { get set }
    /// The box the element moves from. Nil for an element with no source box.
    var sourceBBox: [Int]? { get set }
    /// The label's first line.
    var canvasLabel: String { get }
    var canvasTint: BBoxTint { get }
    var isStruckThrough: Bool { get }
}

extension BBoxCanvasElement {
    var sourceBBox: [Int]? {
        get { nil }
        // swiftlint:disable:next unused_setter_value
        set {}
    }

    var isStruckThrough: Bool {
        false
    }
}

extension Array where Element: BBoxCanvasElement {
    /// Moves an element one place toward the front (`offset` 1) or the back (-1) of
    /// the stacking order. At either end, or for an unknown id, nothing changes.
    mutating func moveElement(id: UUID, by offset: Int) {
        guard let index = firstIndex(where: { $0.id == id }), indices.contains(index + offset) else { return }
        swapAt(index, index + offset)
    }
}

// MARK: - BBoxCardContext

/// What the canvas's side panel hands each element card: the box's colour, its
/// selection state, and the actions that tie the card to its rectangle.
struct BBoxCardContext {
    let accentColor: Color
    let isSelected: Bool
    /// Selects the card's rectangle on a tap. Nil for a card with no canvas
    /// selection to drive (an inline list), which then takes no tap gesture.
    let onSelect: (() -> Void)?
    /// Selects the rectangle when one of the card's text fields gains focus.
    let onTextFocus: () -> Void
    let onRemove: () -> Void
    /// Stacking-order actions. Nil hides the controls (a single element).
    let onMoveForward: (() -> Void)?
    let onMoveBackward: (() -> Void)?
}
