import SwiftUI

extension View {
    /// A window banner's chrome (HIG-W3-12): an inline tinted row under the toolbar, not
    /// a second bar, so the toolbar stays the window's one layer of chrome.
    func bannerRow() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Radius.container).fill(.fill.quaternary))
            // Half the gap on each side: 6pt between banners, and 3pt to the toolbar and panes.
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
    }
}
