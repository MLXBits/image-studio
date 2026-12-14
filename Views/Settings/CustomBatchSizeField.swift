import SwiftUI

/// The custom batch size in Settings. It clamps to the allowed range when the field
/// loses focus or is submitted, not per keystroke: typing "15" with a minimum of 2
/// would otherwise clamp the "1" to 2 and give "25".
struct CustomBatchSizeField: View {
    @Binding var count: Int

    private let range = AppSettings.batchShortcutCustomRange

    var body: some View {
        TextField("Custom Batch Size", value: Binding(
            get: { count },
            set: { typed in
                let clamped = typed.clamped(to: range)
                if clamped != count || typed != clamped {
                    count = clamped
                }
            }
        ), format: .number)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 56)
        Text("\(range.lowerBound)–\(range.upperBound)")
            .font(.caption).foregroundStyle(.secondary)
    }
}
