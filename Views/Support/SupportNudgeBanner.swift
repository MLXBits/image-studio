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
                    // Never a fixed vertical size: the window's minimum is measured at a narrow
                    // width, where the whole message wraps taller than the window (#181).
                    .lineLimit(2)
                    // The whole message, when two lines cut it short.
                    .help(SupportNudge.message)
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
