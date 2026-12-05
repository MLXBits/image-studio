import CoreGraphics

/// Zoom and pan for an image fitted into a pane: the full-size viewer's one
/// image, or Compare's two panes, which share one scale and offset.
///
/// The view applies `scaleEffect(scale)` anchored at the pane's centre, then
/// `offset(offset)`. The offset is clamped so a zoomed image never drags past
/// the pane's edges, and is zero whenever the image is at fit.
nonisolated struct ImageZoomState: Equatable {
    /// What the state is clamped against: the images' pixel sizes, the pane's
    /// frame in SwiftUI `.global` space, and the padding each image fits inside.
    struct Fit {
        var images: [CGSize]
        var frame: CGRect
        var padding: CGFloat

        /// Whether every image has the first one's size, so one scale shows them
        /// all at actual size.
        var imagesShareASize: Bool {
            Set(images.map { [$0.width, $0.height] }).count <= 1
        }

        /// The first image's scale at fit, in points per pixel; nil before layout.
        var fittedScale: CGFloat? {
            guard let image = images.first, image.width > 0, image.height > 0 else { return nil }
            let availW = frame.width - 2 * padding
            let availH = frame.height - 2 * padding
            guard availW > 0, availH > 0 else { return nil }
            return min(availW / image.width, availH / image.height)
        }

        /// How far the offset may go on each axis at `scale`. With two images,
        /// the further of the two on each axis, so each can reach its own edges.
        func limit(at scale: CGFloat) -> CGSize {
            let limits = images.map {
                ImageZoomState.panLimit(imageSize: $0, pane: frame.size, padding: padding, scale: scale)
            }
            return CGSize(width: limits.map(\.width).max() ?? 0, height: limits.map(\.height).max() ?? 0)
        }
    }

    /// A drag in progress: the offset when it began, and its translation so far.
    private struct Drag: Equatable {
        var base: CGSize
        var translation: CGSize
    }

    /// What the zoom readout shows while zoomed.
    enum Readout: Equatable {
        /// Points per image pixel, the View ▸ Actual Size convention: 2.5 reads "250%".
        case percent(CGFloat)
        /// The scale over fit, for images of different sizes, where no one
        /// percentage is true of them all (or before layout): 2 reads "2.0×".
        case factor(CGFloat)
    }

    static let minScale: CGFloat = 1
    static let maxScale: CGFloat = 12
    /// View ▸ Zoom In's step, and Zoom Out's.
    static let keyStep: CGFloat = 1.5

    /// How far an image fitted into `pane` (inside `padding`) and zoomed by
    /// `scale` can pan before its edge comes inside the pane.
    static func panLimit(imageSize: CGSize, pane: CGSize, padding: CGFloat, scale: CGFloat) -> CGSize {
        let availW = max(0, pane.width - 2 * padding)
        let availH = max(0, pane.height - 2 * padding)
        guard imageSize.width > 0, imageSize.height > 0, availW > 0, availH > 0 else { return .zero }
        let fit = min(availW / imageSize.width, availH / imageSize.height)
        return CGSize(
            width: max(0, (imageSize.width * fit * scale - pane.width) / 2),
            height: max(0, (imageSize.height * fit * scale - pane.height) / 2)
        )
    }

    private(set) var scale: CGFloat = minScale
    private(set) var offset: CGSize = .zero
    /// Nil between drags.
    private var drag: Drag?

    var isZoomed: Bool {
        scale > Self.minScale
    }

    /// Multiplies the scale by `factor`, kept between fit and `maxScale`.
    /// With a `pointer` (in `.global` space), the image point under it stays
    /// put; without one, the offset is kept. Does nothing before layout.
    mutating func zoom(by factor: CGFloat, toward pointer: CGPoint?, in fit: Fit) {
        guard fit.frame.width > 0, fit.frame.height > 0 else { return }
        let newScale = min(max(scale * factor, Self.minScale), Self.maxScale)
        guard newScale != scale else { return }
        let applied = newScale / scale
        scale = newScale
        var proposed = offset
        if let pointer {
            // The pointer relative to the pane's centre, the scale anchor.
            let vx = pointer.x - fit.frame.midX
            let vy = pointer.y - fit.frame.midY
            proposed = CGSize(width: vx - applied * (vx - offset.width), height: vy - applied * (vy - offset.height))
        }
        offset = isZoomed ? clamped(proposed, in: fit) : .zero
        // At fit the view removes the pan gesture, whose `onEnded` may then
        // never run: end the drag here, so the next one starts fresh.
        if !isZoomed {
            drag = nil
        }
        // A zoom mid-drag moved the image: re-base the drag on where it is now,
        // so its next movement continues from here instead of jumping back.
        if let translation = drag?.translation {
            drag?.base = CGSize(width: offset.width - translation.width, height: offset.height - translation.height)
        }
    }

    /// Moves the image by a drag's total `translation` since the drag began.
    mutating func pan(by translation: CGSize, in fit: Fit) {
        let base = drag?.base ?? offset
        drag = Drag(base: base, translation: translation)
        offset = clamped(CGSize(width: base.width + translation.width, height: base.height + translation.height), in: fit)
    }

    /// View ▸ Actual Size: one image pixel to a point, about the centre. An image
    /// smaller than the pane stays at fit, the smallest scale there is.
    mutating func zoomToActualSize(in fit: Fit) {
        guard let fitted = fit.fittedScale else { return }
        zoom(by: 1 / (fitted * scale), toward: nil, in: fit)
    }

    /// The zoom readout's value; nil at fit, where the readout hides. A caller
    /// still loading some of its images passes `allLoaded: false`, so the sizes
    /// it has can't stand for the rest.
    func readout(in fit: Fit, allLoaded: Bool = true) -> Readout? {
        guard isZoomed else { return nil }
        if allLoaded, fit.imagesShareASize, let fitted = fit.fittedScale {
            return .percent(fitted * scale)
        }
        return .factor(scale)
    }

    /// Moves a zoomed image by one scroll step, as a scroll view moves its content.
    /// Does nothing at fit, or while a drag is moving the image.
    mutating func scroll(by delta: CGSize, in fit: Fit) {
        guard isZoomed, drag == nil else { return }
        offset = clamped(CGSize(width: offset.width + delta.width, height: offset.height + delta.height), in: fit)
    }

    mutating func endPan(in fit: Fit) {
        drag = nil
        offset = clamped(offset, in: fit)
    }

    mutating func reset() {
        self = Self()
    }

    private func clamped(_ proposed: CGSize, in fit: Fit) -> CGSize {
        let limit = fit.limit(at: scale)
        return CGSize(
            width: min(max(proposed.width, -limit.width), limit.width),
            height: min(max(proposed.height, -limit.height), limit.height)
        )
    }
}
