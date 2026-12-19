import SwiftUI

/// Pick and Reject toggles and five stars: the culling keys for the pointer, in
/// the preview pane and over the full-size viewer (HIG-W7-12). Clicking an active
/// flag clears it; clicking the current top star clears down one.
struct CullControls: View {
    let flag: PickFlag?
    let rating: Int
    /// The flag to set, already toggled.
    let onSetFlag: (PickFlag?) -> Void
    let onSetRating: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button { onSetFlag(flag == .pick ? nil : .pick) } label: {
                Image(systemName: flag == .pick ? "flag.fill" : "flag")
                    .foregroundStyle(flag == .pick ? ColorRole.pick : .secondary)
            }
            .buttonStyle(.iconButton)
            .iconLabel("Pick", help: "Pick (P)")
            .accessibilitySelected(flag == .pick)

            Button { onSetFlag(flag == .reject ? nil : .reject) } label: {
                // Filled when rejected: the hue alone doesn't say it.
                // The reject flag's on and off states, not a clear or close.
                // swiftlint:disable:next legacy_symbol
                Image(systemName: flag == .reject ? "xmark.circle.fill" : "xmark")
                    .foregroundStyle(flag == .reject ? ColorRole.reject : .secondary)
            }
            .buttonStyle(.iconButton)
            .iconLabel("Reject", help: "Reject (X)")
            .accessibilitySelected(flag == .reject)

            Divider().frame(height: 14)

            // Compact and abutting: five 22pt frames give a wider pitch than the old
            // ~13pt glyphs at spacing 3, without stretching the row to 5 × 28pt.
            HStack(spacing: 0) {
                ForEach(1 ... 5, id: \.self) { star in
                    Button { onSetRating(rating == star ? star - 1 : star) } label: {
                        Image(systemName: star <= rating ? "star.fill" : "star")
                            .foregroundStyle(star <= rating ? ColorRole.rating : .secondary)
                    }
                    .buttonStyle(.iconButtonCompact)
                    .iconLabel("Rate \(star)")
                    .accessibilitySelected(star == rating)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Rating")
            .accessibilityValue(rating == 0 ? Text("Not rated") : Text("\(rating) of 5"))
        }
    }
}

/// A context menu's Rating submenu: None, then one to five stars, checked at
/// the current rating.
struct RatingPicker: View {
    let rating: Int
    let onRate: (Int) -> Void

    var body: some View {
        Picker("Rating", selection: Binding(get: { rating }, set: { onRate($0) })) {
            Text("None").tag(0)
            ForEach(1 ... 5, id: \.self) { stars in
                Text(String(repeating: "★", count: stars)).tag(stars)
            }
        }
    }
}

/// A context menu's Flag submenu: Pick, Reject or None, checked at the current
/// flag, as the gallery's menu has it.
struct FlagPicker: View {
    let flag: PickFlag?
    let onSet: (PickFlag?) -> Void

    var body: some View {
        Picker("Flag", selection: Binding(get: { flag }, set: { onSet($0) })) {
            Text("Pick").tag(PickFlag?.some(.pick))
            Text("Reject").tag(PickFlag?.some(.reject))
            Text("None").tag(PickFlag?.none)
        }
    }
}
