import SwiftUI

/// How a typed slider value becomes the stored one.
nonisolated enum SliderValue {
    /// `typed` clamped to `range`, snapped to the nearest `range.lowerBound + k * step`
    /// when `step` is set, and clamped again. An empty field (nil) keeps `previous`.
    static func committed(_ typed: Double?, range: ClosedRange<Double>, step: Double?, previous: Double) -> Double {
        guard let typed, typed.isFinite else { return previous }
        var result = min(max(typed, range.lowerBound), range.upperBound)
        if let step, step > 0 {
            let steps = ((result - range.lowerBound) / step).rounded()
            result = range.lowerBound + steps * step
        }
        return min(max(result, range.lowerBound), range.upperBound)
    }
}

/// The number beside a slider, as a small field you can type into. The value is clamped
/// and snapped to the slider's step when the field commits, never mid-keystroke.
struct SliderValueField: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var fractionDigits = 1
    let label: LocalizedStringKey
    /// What the field shows while editing; `value` is written only on commit.
    @State private var draft: Double?

    var body: some View {
        TextField(label, value: $draft, format: .number.precision(.fractionLength(fractionDigits)))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.system(.caption, design: .monospaced))
            .multilineTextAlignment(.trailing)
            .frame(width: 44)
            .accessibilityLabel(label)
            .commitsOnFocusLoss {
                value = SliderValue.committed(draft, range: range, step: step, previous: value)
                draft = value
            }
            .onAppear { draft = value }
            .onChange(of: value) { draft = value }
    }
}
