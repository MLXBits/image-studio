import SwiftUI

extension View {
    /// A window banner's chrome (HIG-W3-12): an inline tinted row under the toolbar, not
    /// a second bar, so the toolbar stays the window's one layer of chrome.
    func bannerRow() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(.fill.quaternary))
            .padding(.horizontal, 10)
            .padding(.top, 6)
    }
}
