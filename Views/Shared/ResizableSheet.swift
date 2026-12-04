import AppKit
import SwiftUI

extension View {
    /// Lets the user drag a sheet's edges, down to `min`, and opens it at `ideal`
    /// (HIG-W4-07). A SwiftUI sheet's window is not resizable on macOS whatever
    /// its content's frame allows, and opens at its content's minimum.
    func resizableSheet(min: CGSize, ideal: CGSize) -> some View {
        frame(minWidth: min.width, maxWidth: .infinity, minHeight: min.height, maxHeight: .infinity)
            .background {
                WindowAccessor { window in
                    window.styleMask.insert(.resizable)
                    // Constraints, not `contentMinSize`: SwiftUI resets that to zero
                    // on every layout pass of a sheet.
                    if let content = window.contentView {
                        NSLayoutConstraint.activate([
                            content.widthAnchor.constraint(greaterThanOrEqualToConstant: min.width),
                            content.heightAnchor.constraint(greaterThanOrEqualToConstant: min.height),
                        ])
                    }
                    // After SwiftUI's first sizing pass, which would undo it.
                    _ = Task { window.setContentSize(ideal) }
                }
            }
    }
}
