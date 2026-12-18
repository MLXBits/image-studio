import SwiftUI

// What floats over an image: badges on a dark material, and dimming behind clear
// glass (HIG-W8-27). Materials only here; the system makes them opaque under Reduce
// Transparency, and our own dimming turns near-opaque with it (`Scrim`).

private struct ImageBadge<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: shape)
            // Dark in either appearance, so the badge reads over any image and its role
            // glyphs take their Dark variants.
            .environment(\.colorScheme, .dark)
    }
}

private struct MediaDimming<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content.background {
            shape
                .fill(ColorRole.scrim.opacity(Scrim.opacity(base: 0.35, reduceTransparency: reduceTransparency)))
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// A badge over an image: a dark material in `shape`.
    func imageBadge(in shape: some Shape = Capsule()) -> some View {
        modifier(ImageBadge(shape: shape))
    }

    /// The HIG's 35% dimming layer behind clear glass over media, in the glass's shape.
    func mediaDimming(in shape: some Shape) -> some View {
        modifier(MediaDimming(shape: shape))
    }
}
