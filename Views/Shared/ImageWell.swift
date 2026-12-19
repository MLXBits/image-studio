import CoreGraphics

/// Where the preview pane's image well sits, and what floats over it.
nonisolated enum ImageWell {
    /// The well's inset from the pane's edges.
    static let inset: CGFloat = 16
    /// The prev/next arrows' inset from the pane's edges: inside the well and clear
    /// of its edge, so their glass never straddles it.
    static let navInset: CGFloat = inset + 8
}
