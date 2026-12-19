import SwiftUI

/// The step ← or → takes through an ordered set of images: previous or next in
/// reading order, so the keys swap under a right-to-left layout (HIG-W8-19).
nonisolated enum ArrowStep {
    /// -1 for previous, +1 for next, nil for any key other than ← (123) and → (124).
    static func step(keyCode: UInt16, layoutDirection: LayoutDirection) -> Int? {
        let forward: Int = layoutDirection == .rightToLeft ? -1 : 1
        switch keyCode {
        case 123: return -forward
        case 124: return forward
        default: return nil
        }
    }
}
