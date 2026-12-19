import SwiftUI

// MARK: - Card chrome

/// The frame every family's element card sits in: a faint fill and border, which
/// take the box's colour while its rectangle is selected, and tap-to-select when
/// the card has a rectangle to select.
private struct BBoxCardChrome: ViewModifier {
    let tint: Color
    let isSelected: Bool
    let name: Text
    let onSelect: (() -> Void)?
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: Radius.container)
                    .fill(isSelected ? tint.opacity(0.12) : Color(nsColor: Chrome.fill(contrast)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.container)
                    .strokeBorder(
                        isSelected ? tint : Color(nsColor: Chrome.stroke(contrast)),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .panelContainer()
            .modifier(SelectOnTap(name: name, isSelected: isSelected, action: onSelect))
    }
}

/// Applies a tap-to-select gesture only when an action is provided, using a
/// simultaneous gesture so the embedded text editors still receive clicks. The
/// card can't be a button around its own fields, so VoiceOver gets the select as
/// an action on it.
private struct SelectOnTap: ViewModifier {
    let name: Text
    let isSelected: Bool
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded(action))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(name)
                .accessibilitySelected(isSelected)
                .accessibilityAction(named: Text("Select Box"), action)
        } else {
            content
        }
    }
}

extension View {
    /// Frames an element card: see `BBoxCardChrome`. `name` is what VoiceOver
    /// calls the card.
    func bboxCardChrome(tint: Color, isSelected: Bool, name: Text, onSelect: (() -> Void)?) -> some View {
        modifier(BBoxCardChrome(tint: tint, isSelected: isSelected, name: name, onSelect: onSelect))
    }
}

// MARK: - Z-order menu

/// Bring-forward / send-backward, as a menu in one standard slot. Side by side these
/// were two 11pt-wide targets — the narrowest controls in the app — and there is no
/// room in a card's rail to give each a full-width one.
struct BBoxZOrderMenu: View {
    let onMoveForward: (() -> Void)?
    let onMoveBackward: (() -> Void)?

    var body: some View {
        Menu {
            Button("Bring Forward") { onMoveForward?() }
                .disabled(onMoveForward == nil)
            Button("Send Backward") { onMoveBackward?() }
                .disabled(onMoveBackward == nil)
        } label: {
            Image(systemName: "square.3.layers.3d")
                .font(.caption)
                .foregroundStyle(.secondary)
                .iconMenuLabel()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .iconLabel("Reorder", help: "Reorder this element")
    }
}
