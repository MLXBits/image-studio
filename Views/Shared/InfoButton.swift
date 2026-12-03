import SwiftUI

/// A small ⓘ button that shows a popover with a title and description: inline
/// help longer than a tooltip holds.
struct InfoButton: View {
    let title: String
    let description: String
    var actionLabel: String = ""
    var action: (() -> Void)?
    @State private var showing = false

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary.opacity(0.7))
        }
        // Compact: ⓘ sits inline beside .caption2 field labels throughout the params
        // panels, where a 28pt frame would stretch the label rows.
        .buttonStyle(.iconButtonCompact)
        .accessibilityLabel("About \(title)")
        .accessibilityHint("Shows more information")
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .fontWeight(.semibold)
                    .font(.callout)
                Divider()
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let action, !actionLabel.isEmpty {
                    Divider()
                    Button {
                        action()
                        showing = false
                    } label: {
                        Label(actionLabel, systemImage: "folder")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
            }
            .padding(14)
            .frame(width: 260)
        }
    }
}
