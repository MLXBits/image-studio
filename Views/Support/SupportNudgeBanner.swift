import SwiftUI

/// The one-time support nudge above the panes (spec §5). Either button
/// retires it for good.
struct SupportNudgeBanner: View {
    @Environment(SupportStore.self) private var support
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if support.showsNudge {
            HStack(spacing: 8) {
                Image(systemName: Symbol.support)
                    .foregroundStyle(ColorRole.supportHeart)
                    .font(.caption)
                    .accessibilityHidden(true)
                Text(SupportNudge.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("No Thanks") { support.retireNudge() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Leave a Tip…") {
                    support.retireNudge()
                    openWindow(id: SupportView.windowID)
                }
                // Bordered: Generate is the window's one prominent button (HIG-W3-10).
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .bannerRow()
        }
    }
}
