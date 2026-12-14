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
            // Drop floating-point drift (7 x 0.05 is 0.35000000000000003).
            let places = max(decimalPlaces(step), decimalPlaces(range.lowerBound))
            let scale = pow(10.0, Double(places))
            result = (result * scale).rounded() / scale
        }
        return min(max(result, range.lowerBound), range.upperBound)
    }

    /// How many digits `number` has after the decimal point, up to 10.
    private static func decimalPlaces(_ number: Double) -> Int {
        var places = 0
        var scaled = number
        while places < 10, abs(scaled - scaled.rounded()) > 1e-9 {
            scaled *= 10
            places += 1
        }
        return places
    }
}

/// The number beside a slider, as a small field you can type into. The value is clamped
/// and snapped to the slider's step when the field commits, never mid-keystroke.
struct SliderValueField: View {
    /// What the field shows while editing; `value` is written only on commit.
    @State private var draft: Double?
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var fractionDigits = 1
    /// The accessibility name, which names the value apart from its slider ("Guidance value").
    let label: LocalizedStringKey
    /// A suffix after the field, such as "%".
    var unit: LocalizedStringKey?

    var body: some View {
        HStack(spacing: 2) {
            // The setter commits (see SeedField): the value is right as soon as
            // editing ends. An empty field arrives as nil and keeps the previous value.
            TextField(label, value: Binding(
                get: { draft },
                set: { typed in
                    let new = SliderValue.committed(typed, range: range, step: step, previous: value)
                    if new != value {
                        value = new
                    }
                    draft = value
                }
            ), format: .number.precision(.fractionLength(fractionDigits)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .font(.caption.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 44)
                .accessibilityLabel(label)
                .onChange(of: value) { draft = value }
            if let unit {
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    init(
        value: Binding<Double>, range: ClosedRange<Double>, step: Double? = nil, fractionDigits: Int = 1,
        label: LocalizedStringKey, unit: LocalizedStringKey? = nil
    ) {
        _value = value
        self.range = range
        self.step = step
        self.fractionDigits = fractionDigits
        self.label = label
        self.unit = unit
        _draft = State(initialValue: value.wrappedValue)
    }
}

/// Drift removal for percentages: 0.55 x 100 is 55.00000000000001.
nonisolated enum Percent {
    static func rounded(_ value: Double) -> Double {
        (value * 1e6).rounded() / 1e6
    }
}

extension Binding<Double> {
    /// A fraction shown as a percentage: 0.6 reads as 60, and 60 is stored as 0.6.
    var asPercent: Binding<Double> {
        Binding(get: { Percent.rounded(wrappedValue * 100) }, set: { wrappedValue = $0 / 100 })
    }
}
