import SwiftUI

// The Kandinsky ImageSR controls the Upscale sheet and Settings ▸ Models both show. Each keeps its
// standard label, so a form lays it out as a row and the sheet hides it under its own heading.

struct KandinskyScalePicker: View {
    @Binding var scale: Int

    var body: some View {
        Picker("Scale", selection: $scale) {
            Text("1× Enhance").tag(1)
            Text("2×").tag(2)
            Text("4×").tag(4)
        }
    }
}

struct KandinskyModelPicker: View {
    @Binding var isFlash: Bool

    var body: some View {
        Picker("Model", selection: $isFlash) {
            Text("Flash 2B — fast").tag(true)
            Text("4B — quality").tag(false)
        }
    }
}

struct KandinskyPrecisionPicker: View {
    @Binding var quantize: Int

    var body: some View {
        Picker("Precision", selection: $quantize) {
            Text("BF16").tag(0)
            Text("8-bit").tag(8)
            Text("4-bit").tag(4)
        }
    }
}

/// Creativity's heading, value field and slider. Whole numbers, 0 to 8.
struct KandinskyCreativitySlider: View {
    @Binding var creativity: Int
    var headingFont: Font = .body

    private let defaultValue = Double(KandinskyModel.defaultCreativity)

    private var value: Binding<Double> {
        Binding { Double(creativity) } set: { creativity = Int($0.rounded()) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Creativity").font(headingFont)
                Spacer()
                SliderValueField(value: value, range: 0 ... 8, step: 1, fractionDigits: 0, label: "Creativity value")
            }
            // Fills from the default, so the bar shows how far the value is from it.
            Slider(value: value, in: 0 ... 8, step: 1, neutralValue: defaultValue) {
                Text("Creativity")
            } tick: { step in
                if step == defaultValue {
                    SliderTick(step) {
                        Text("Default").font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    SliderTick(step)
                }
            }
            .labelsHidden()
            Text("Lower stays closer to the original; higher invents more detail.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
