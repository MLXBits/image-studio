import CoreGraphics

/// The main window's pane row in one place: the params column, the preview and gallery
/// split, and the queue inspector beside them (HIG-W1-05). The params column is a fixed
/// 350pt (its rows are budgeted against it, see AGENTS.md) that hides itself when the
/// row can't hold it, rather than clipping.
nonisolated enum PaneLayout {
    /// The params column and the divider after it.
    static let params: CGFloat = 350
    static let paramsDivider: CGFloat = 1
    /// The preview's usual minimum, and how far it yields on a tight screen with the queue open.
    static let previewMin: CGFloat = 320
    static let previewFloor: CGFloat = 160
    static let galleryMin: CGFloat = 160
    static let galleryMax: CGFloat = 500
    /// The split view's thin divider between the preview and the gallery.
    static let splitDivider: CGFloat = 1
    static let inspectorMin: CGFloat = 300
    static let inspectorIdeal: CGFloat = 360

    /// A half-screen tile on any current MacBook (user decision): the app is for a full
    /// screen or a second display, not a side view. Params hide below ``minRowWidth``.
    static let windowMinWidth: CGFloat = 700

    /// The preview's minimum. With params and the queue both showing on a screen too
    /// narrow for all four panes at their minimums, the preview gives way, down to
    /// ``previewFloor``: the queue never hides params. A nil screen is unlimited.
    static func previewMinWidth(params: Bool, queueOpen: Bool, screenWidth: CGFloat?) -> CGFloat {
        guard params, queueOpen, let screenWidth else { return previewMin }
        let room = screenWidth - inspectorMin - Self.params - paramsDivider - splitDivider - galleryMin
        return min(max(room, previewFloor), previewMin)
    }

    /// The queue's ideal width. AppKit makes room for the queue at its ideal width, not
    /// its minimum, so on a tight screen the ideal is what's left beside the row (the
    /// preview having yielded), down to ``inspectorMin``. A nil screen is unlimited.
    static func inspectorIdealWidth(params: Bool, screenWidth: CGFloat?) -> CGFloat {
        guard let screenWidth else { return inspectorIdeal }
        let room = screenWidth - minRowWidth(params: params, queueOpen: true, screenWidth: screenWidth)
        return min(max(room, inspectorMin), inspectorIdeal)
    }

    /// The narrowest the row can be: params (if shown), the preview, the divider and the gallery.
    static func minRowWidth(params: Bool, queueOpen: Bool, screenWidth: CGFloat?) -> CGFloat {
        (params ? Self.params + paramsDivider : 0)
            + previewMinWidth(params: params, queueOpen: queueOpen, screenWidth: screenWidth)
            + splitDivider + galleryMin
    }

    /// Params show when the user wants them and the row has room. A row not yet
    /// measured (0) takes the preference, so the first frame doesn't hide them.
    static func paramsVisible(preference: Bool, rowWidth: CGFloat, queueOpen: Bool, screenWidth: CGFloat?) -> Bool {
        guard preference else { return false }
        guard rowWidth > 0 else { return true }
        return rowWidth + 0.5 >= minRowWidth(params: true, queueOpen: queueOpen, screenWidth: screenWidth)
    }

    /// The row's own minimum. With the queue open and params showing it holds params,
    /// so opening the queue grows the window rather than hiding them. Otherwise it is
    /// the row without params (481, under the window's minimum), so the user can narrow
    /// the window past them.
    static func rowFrameMinWidth(paramsVisible: Bool, queueOpen: Bool, screenWidth: CGFloat?) -> CGFloat {
        minRowWidth(params: paramsVisible && queueOpen, queueOpen: queueOpen, screenWidth: screenWidth)
    }

    /// The window frame that fits params: unchanged when they already fit, otherwise
    /// wider by the shortfall and kept inside `visibleFrame`. Nil when the screen can't fit them.
    static func frameToShowParams(
        windowFrame: CGRect, rowWidth: CGFloat, queueOpen: Bool, visibleFrame: CGRect
    ) -> CGRect? {
        let shortfall = minRowWidth(params: true, queueOpen: queueOpen, screenWidth: visibleFrame.width) - rowWidth
        guard shortfall > 0.5 else { return windowFrame }
        var frame = windowFrame
        frame.size.width += shortfall
        guard frame.width <= visibleFrame.width else { return nil }
        return frameOnScreen(frame, visibleFrame: visibleFrame)
    }

    /// The queue grew `frame` rightward from `before`: moved back left by as much of
    /// that growth as went past the screen's edge. A window the user left partly off
    /// screen keeps its overhang.
    static func frameAfterGrowth(_ frame: CGRect, from before: CGRect, visibleFrame: CGRect) -> CGRect {
        let growth = frame.maxX - max(before.maxX, visibleFrame.maxX)
        guard growth > 0 else { return frame }
        var frame = frame
        frame.origin.x = max(frame.minX - growth, visibleFrame.minX)
        return frame
    }

    /// `frame` moved sideways, never resized, to lie inside `visibleFrame` where it fits.
    static func frameOnScreen(_ frame: CGRect, visibleFrame: CGRect) -> CGRect {
        var frame = frame
        if frame.maxX > visibleFrame.maxX {
            frame.origin.x = visibleFrame.maxX - frame.width
        }
        frame.origin.x = max(frame.minX, visibleFrame.minX)
        return frame
    }
}
