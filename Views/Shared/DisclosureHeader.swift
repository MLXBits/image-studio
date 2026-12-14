import SwiftUI

/// The chevron of a disclosure header: down when open, forward when closed.
struct DisclosureChevron: View {
    let isExpanded: Bool

    var body: some View {
        Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
            .font(.caption2)
            .frame(width: 10)
            .accessibilityHidden(true)
    }
}

/// A button that opens and closes a section: the chevron, then `label`. Only this
/// button toggles, so controls placed beside it (an info button, a count, Reset)
/// don't flip the section.
struct DisclosureHeader<Label: View>: View {
    @Binding var isExpanded: Bool
    @ViewBuilder let label: Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 4) {
                DisclosureChevron(isExpanded: isExpanded)
                    .foregroundStyle(.secondary)
                label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Both traits: the header alone could take the button role away.
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
    }
}
