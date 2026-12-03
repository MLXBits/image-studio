import SwiftUI

/// A megapixel target: a number field, clamped to the allowed range, and "MP".
struct MegapixelField: View {
    /// The field's name for VoiceOver; the row's label shows it.
    let title: LocalizedStringKey
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 4) {
            // The title of a `value:format:` field is a *label*, not placeholder text —
            // left visible it renders beside the box and wraps ("0.2 5").
            TextField(title, value: $value, format: .number.precision(.fractionLength(0 ... 2)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 60)
                .multilineTextAlignment(.trailing)
                .onChange(of: value) { _, v in
                    let clamped = DimensionConstraints.clampMegapixels(v)
                    if clamped != v {
                        value = clamped
                    }
                }
            Text("MP")
                .foregroundStyle(.secondary)
        }
    }
}
