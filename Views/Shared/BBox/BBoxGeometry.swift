import SwiftUI

// MARK: - Resize handle

enum BBoxResizeHandle: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
    case topMid, bottomMid, leftMid, rightMid
}

// MARK: - BBoxGeometry

/// Stateless coordinate math for the bbox editor. Bounding boxes are
/// `[y_min, x_min, y_max, x_max]` in 0–1000 normalized space; `canvas` is the
/// fitted pixel size of the drawing surface.
enum BBoxGeometry {
    /// Rule-of-thirds + center line positions (in canvas pixels) for the guide
    /// overlay. `verticalThirds`/`horizontalThirds` are the two thirds lines on
    /// each axis; `centerX`/`centerY` are the center cross.
    struct GuideLines: Equatable {
        var verticalThirds: [CGFloat]
        var horizontalThirds: [CGFloat]
        var centerX: CGFloat
        var centerY: CGFloat
    }

    /// Pixel rect for a normalized bbox on a canvas of the given size.
    static func normRect(_ bbox: [Int], in canvas: CGSize) -> CGRect {
        guard bbox.count == 4 else { return .zero }
        let x = canvas.width * CGFloat(bbox[1]) / 1000
        let y = canvas.height * CGFloat(bbox[0]) / 1000
        let w = canvas.width * CGFloat(bbox[3] - bbox[1]) / 1000
        let h = canvas.height * CGFloat(bbox[2] - bbox[0]) / 1000
        return CGRect(x: x, y: y, width: max(1, w), height: max(1, h))
    }

    /// Pixel point → 0–1000 normalized point.
    static func toNorm(_ pt: CGPoint, in canvas: CGSize) -> CGPoint {
        CGPoint(x: pt.x / canvas.width * 1000, y: pt.y / canvas.height * 1000)
    }

    /// Clamps a pixel point to the canvas bounds.
    static func clamp(_ pt: CGPoint, in canvas: CGSize) -> CGPoint {
        CGPoint(
            x: max(0, min(canvas.width, pt.x)),
            y: max(0, min(canvas.height, pt.y))
        )
    }

    /// Normalized, min/max-ordered, 0–1000-clamped bbox from two drag endpoints.
    static func normalizeBox(from start: CGPoint, to end: CGPoint, in canvas: CGSize) -> [Int] {
        let n1 = toNorm(start, in: canvas)
        let n2 = toNorm(end, in: canvas)
        let y1 = Int(min(n1.y, n2.y).rounded())
        let x1 = Int(min(n1.x, n2.x).rounded())
        let y2 = Int(max(n1.y, n2.y).rounded())
        let x2 = Int(max(n1.x, n2.x).rounded())
        return [
            max(0, min(y1, 1000)), max(0, min(x1, 1000)),
            max(0, min(y2, 1000)), max(0, min(x2, 1000)),
        ]
    }

    /// Whether a normalized point falls inside a bbox.
    static func contains(_ pt: CGPoint, bbox: [Int]) -> Bool {
        guard bbox.count == 4 else { return false }
        return pt.x >= CGFloat(bbox[1]) && pt.x <= CGFloat(bbox[3])
            && pt.y >= CGFloat(bbox[0]) && pt.y <= CGFloat(bbox[2])
    }

    /// Pixel position of a resize handle on a rect.
    static func handlePoint(_ handle: BBoxResizeHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .topMid: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .leftMid: CGPoint(x: rect.minX, y: rect.midY)
        case .rightMid: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomMid: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    /// The box colour for a tint. `object` and `text` get a distinct shade within
    /// their colour family (green for objects, blue for text), spread by index with a
    /// golden-ratio step so adjacent boxes are easy to tell apart while staying
    /// recognisably green/blue. Each edit tint is one fixed colour.
    static func boxColor(at index: Int, tint: BBoxTint) -> Color {
        switch tint {
        case .object: shade(at: index, baseHue: 0.36)
        case .text: shade(at: index, baseHue: 0.58)
        case .new: Color(hue: 0.33, saturation: 0.75, brightness: 0.80)
        case .remove: Color(hue: 0.0, saturation: 0.75, brightness: 0.90)
        case .move: Color(hue: 0.11, saturation: 0.85, brightness: 0.95)
        case .keep: Color(hue: 0.62, saturation: 0.65, brightness: 0.90)
        }
    }

    private static func shade(at index: Int, baseHue: Double) -> Color {
        let frac = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1)
        let hue = baseHue + (frac - 0.5) * 0.10 // ±0.05 jitter — stays in family
        let saturation = 0.55 + frac * 0.40 // 0.55…0.95
        let brightness = 0.95 - frac * 0.30 // 0.95…0.65
        return Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    /// The element box containing the normalized point, in the order the boxes are
    /// drawn from the top: every target in reverse drawing order (last drawn is on
    /// top), then every source the same way, since all sources are drawn under all
    /// targets. A tap passes no preference. A drag start passes the selection, whose
    /// selected `part` and then its other box are checked first, so a selected box
    /// under another one stays grabbable.
    static func hitTest(
        _ pt: CGPoint, elements: [some BBoxCanvasElement], preferring preferredID: UUID?,
        part preferredPart: BBoxPart = .target
    ) -> BBoxHit? {
        if let preferred = elements.first(where: { $0.id == preferredID }),
           let hit = hit(pt, in: preferred, first: preferredPart) {
            return hit
        }
        if let element = elements.last(where: { contains(pt, bbox: $0.bbox) }) {
            return BBoxHit(id: element.id, part: .target)
        }
        if let element = elements.last(where: { $0.sourceBBox.map { contains(pt, bbox: $0) } ?? false }) {
            return BBoxHit(id: element.id, part: .source)
        }
        return nil
    }

    /// The box a tap selects: the topmost one, as `hitTest` finds it with no preference.
    /// One exception: a tap on the selected element where its target and its source both
    /// hold the point switches the selection to the other box. Without it, a Move whose
    /// boxes coincide (a full-frame box has no room for the offset copy) leaves its
    /// source unreachable, because the target is always on top.
    static func tapHit(
        _ pt: CGPoint, elements: [some BBoxCanvasElement], selected: BBoxHit?
    ) -> BBoxHit? {
        let hit = hitTest(pt, elements: elements, preferring: nil)
        guard let selected, hit == BBoxHit(id: selected.id, part: .target),
              let source = elements.first(where: { $0.id == selected.id })?.sourceBBox,
              contains(pt, bbox: source)
        else { return hit }
        return BBoxHit(id: selected.id, part: selected.part == .target ? .source : .target)
    }

    /// The box of one element containing the point: the `first` part, else the other one.
    private static func hit(_ pt: CGPoint, in element: some BBoxCanvasElement, first: BBoxPart) -> BBoxHit? {
        let parts: [BBoxPart] = first == .target ? [.target, .source] : [.source, .target]
        for part in parts {
            let box = part == .target ? element.bbox : element.sourceBBox
            if let box, contains(pt, bbox: box) {
                return BBoxHit(id: element.id, part: part)
            }
        }
        return nil
    }

    /// Translates a bbox by a normalized delta, keeping its size and staying in bounds.
    static func moved(_ original: [Int], delta: CGSize) -> [Int]? {
        guard original.count == 4 else { return nil }
        let dx = Int(delta.width.rounded())
        let dy = Int(delta.height.rounded())
        let w = original[3] - original[1]
        let h = original[2] - original[0]
        let x1 = max(0, min(1000 - w, original[1] + dx))
        let y1 = max(0, min(1000 - h, original[0] + dy))
        return [y1, x1, y1 + h, x1 + w]
    }

    /// Resizes a bbox by dragging a handle, enforcing a minimum size and bounds.
    static func resized(
        _ original: [Int], handle: BBoxResizeHandle, delta: CGSize, minBox: Int
    ) -> [Int]? {
        guard original.count == 4 else { return nil }
        let dx = Int(delta.width.rounded())
        let dy = Int(delta.height.rounded())
        var y1 = original[0], x1 = original[1], y2 = original[2], x2 = original[3]

        switch handle {
        case .topLeft: y1 += dy; x1 += dx
        case .topMid: y1 += dy
        case .topRight: y1 += dy; x2 += dx
        case .leftMid: x1 += dx
        case .rightMid: x2 += dx
        case .bottomLeft: y2 += dy; x1 += dx
        case .bottomMid: y2 += dy
        case .bottomRight: y2 += dy; x2 += dx
        }

        y1 = max(0, min(y1, 1000)); x1 = max(0, min(x1, 1000))
        y2 = max(0, min(y2, 1000)); x2 = max(0, min(x2, 1000))
        let topHandles: Set<BBoxResizeHandle> = [.topLeft, .topMid, .topRight]
        let leftHandles: Set<BBoxResizeHandle> = [.topLeft, .leftMid, .bottomLeft]
        if y2 - y1 < minBox {
            if topHandles.contains(handle) {
                y1 = y2 - minBox
            } else {
                y2 = y1 + minBox
            }
        }
        if x2 - x1 < minBox {
            if leftHandles.contains(handle) {
                x1 = x2 - minBox
            } else {
                x2 = x1 + minBox
            }
        }
        // Growing to `minBox` against a frame edge pushes the far side out of range.
        // Slide the box back inside, keeping its size.
        (y1, y2) = shiftedIntoFrame(y1, y2)
        (x1, x2) = shiftedIntoFrame(x1, x2)
        return [y1, x1, y2, x2]
    }

    /// Moves a `lo…hi` span by whole units so it lies within 0…1000, keeping its
    /// length. A span longer than 1000 is cut to the frame.
    private static func shiftedIntoFrame(_ lo: Int, _ hi: Int) -> (Int, Int) {
        let length = min(hi - lo, 1000)
        if lo < 0 {
            return (0, length)
        }
        if hi > 1000 {
            return (1000 - length, 1000)
        }
        return (lo, hi)
    }

    // MARK: - Composition guides

    static func gridLines(in canvas: CGSize) -> GuideLines {
        GuideLines(
            verticalThirds: [canvas.width / 3, canvas.width * 2 / 3],
            horizontalThirds: [canvas.height / 3, canvas.height * 2 / 3],
            centerX: canvas.width / 2,
            centerY: canvas.height / 2
        )
    }

    // MARK: - Frame zones (orientation authoring)

    /// Human-readable frame zone for a 0–1000 normalized point, e.g.
    /// "bottom left of frame", "top center of frame", "center of frame". Used to
    /// translate an orientation anchor into `desc` language. `pt.x`/`pt.y` are the
    /// normalized x/y (not the y-first bbox order).
    static func frameZone(forNorm pt: CGPoint) -> String {
        let row = pt.y < 333 ? "top" : (pt.y < 667 ? "center" : "bottom")
        let col = pt.x < 333 ? "left" : (pt.x < 667 ? "center" : "right")
        if row == "center" && col == "center" {
            return "center of frame"
        }
        return "\(row) \(col) of frame"
    }

    /// Largest canvas size with the output aspect ratio that fits `available`.
    static func fitCanvas(width: Int, height: Int, in available: CGSize) -> CGSize {
        let ratio = Double(width) / Double(max(height, 1))
        let maxH = available.height
        let maxW = available.width
        if maxW / ratio <= maxH {
            return CGSize(width: maxW, height: maxW / ratio)
        }
        return CGSize(width: maxH * ratio, height: maxH)
    }
}
