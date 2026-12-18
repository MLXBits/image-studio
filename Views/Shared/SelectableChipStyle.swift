import AppKit
import SwiftUI

/// The one look for a selected chip: the system's selected-content fill, with the
/// label flipped to the matching text colour while the window is key.
enum SelectionChipColors {
    static func fill(isOn: Bool, isKey: Bool) -> NSColor {
        guard isOn else { return .quaternarySystemFill }
        return isKey ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor
    }

    /// A disabled chip reads secondary, except a key selection, which stays legible on its fill.
    static func label(isOn: Bool, isKey: Bool, isEnabled: Bool = true) -> NSColor {
        if isOn, isKey {
            return .alternateSelectedControlTextColor
        }
        return isEnabled ? .labelColor : .secondaryLabelColor
    }
}

private struct SelectionChipModifier<S: Shape>: ViewModifier {
    let isOn: Bool
    let shape: S

    /// Same rule as the gallery's selection colour: only the key window counts as active.
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let isKey = activeState == .key
        content
            .foregroundStyle(Color(nsColor: SelectionChipColors.label(isOn: isOn, isKey: isKey, isEnabled: isEnabled)))
            .background(Color(nsColor: SelectionChipColors.fill(isOn: isOn, isKey: isKey)), in: shape)
    }
}

extension View {
    /// Gives any view the shared chip look. Sets no font and no frame.
    func selectionChip(isOn: Bool) -> some View {
        selectionChip(isOn: isOn, in: RoundedRectangle(cornerRadius: Radius.nestedMinimum))
    }

    func selectionChip(isOn: Bool, in shape: some Shape) -> some View {
        modifier(SelectionChipModifier(isOn: isOn, shape: shape))
    }
}

/// A text chip button: 28 x 22 at least, filled by `selectionChip`.
struct SelectableChipStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 4)
            .frame(minWidth: 28, minHeight: 22)
            .selectionChip(isOn: isOn)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

/// The aspect presets as a grid: 1:1 in a column of its own, then five pairs
/// (landscape above portrait). Arrow keys move through it.
nonisolated enum AspectPresetGrid {
    static let solo: AspectPreset = .sq1h1

    static let pairs: [(AspectPreset, AspectPreset)] = [
        (.w5h4, .w4h5),
        (.w3h2, .w2h3),
        (.w16h9, .w9h16),
        (.w4h3, .w3h4),
        (.w21h9, .w9h21),
    ]

    static func neighbor(of preset: AspectPreset, _ direction: MoveCommandDirection) -> AspectPreset? {
        if preset == .free {
            return solo
        }
        if preset == solo {
            return direction == .right ? pairs.first?.0 : nil
        }
        guard let column = pairs.firstIndex(where: { $0.0 == preset || $0.1 == preset }) else { return nil }
        let isTop = pairs[column].0 == preset
        switch direction {
        case .up: return isTop ? nil : pairs[column].0
        case .down: return isTop ? pairs[column].1 : nil
        case .left:
            guard column > 0 else { return solo }
            return isTop ? pairs[column - 1].0 : pairs[column - 1].1
        case .right:
            guard column + 1 < pairs.count else { return nil }
            return isTop ? pairs[column + 1].0 : pairs[column + 1].1
        @unknown default: return nil
        }
    }
}
