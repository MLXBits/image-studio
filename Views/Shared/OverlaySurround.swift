import AppKit
import SwiftUI

extension Color {
    /// The surround the full-size viewer and Compare draw around images. It follows
    /// the appearance: the window background in Light mode, black in Dark mode, the
    /// neutral surround media apps use there (HIG-W8-04).
    static let overlaySurround = Color(nsColor: NSColor(name: "overlaySurround") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black : .windowBackgroundColor
    })
}
