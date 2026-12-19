import SwiftUI

/// A small ⓘ button that shows a popover with a title and description: inline
/// help longer than a tooltip holds.
struct InfoButton: View {
    let title: String
    let description: Text
    var actionLabel: String = ""
    var action: (() -> Void)?
    @State private var showing = false

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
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
                description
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
                    .buttonStyle(.link)
                }
            }
            .padding(14)
            .frame(width: 260)
        }
    }
}

/// The memberwise init takes a `Text` description, which can carry an inline symbol
/// such as the accent bolt for rapid iteration.
extension InfoButton {
    init(title: String, description: String, actionLabel: String = "", action: (() -> Void)? = nil) {
        self.init(title: title, description: Text(description), actionLabel: actionLabel, action: action)
    }
}
