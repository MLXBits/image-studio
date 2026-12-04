import SwiftUI

/// The DMG's donation links: Ko-fi and GitHub Sponsors.
struct DonationLinksSection: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 10) {
            ForEach(SupportLinks.visible(isAppStore: BuildFlavor.isAppStore)) { link in
                Button { openURL(link.url) } label: { Text(link.title) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }
}
