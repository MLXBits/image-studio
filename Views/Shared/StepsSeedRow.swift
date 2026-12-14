import SwiftUI

/// The Steps and Seed fields on one row, as the per-family panels show them.
struct StepsSeedRow: View {
    @Binding var steps: Int
    @Binding var seed: Int
    /// Supplies the step range and clamping.
    let model: FluxModelVariant
    let stepsInfo: String
    var seedInfo = String(
        localized: "The same seed and prompt make the same image every time. Turn on Random for a new seed each run.",
        comment: "Seed info text"
    )

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    Text("Steps").font(.caption2).fontWeight(.medium).foregroundStyle(.secondary)
                    InfoButton(
                        title: "Denoising Steps",
                        description: stepsInfo
                    )
                }
                Stepper(value: $steps, in: 1 ... model.maxSteps) {
                    // The setter clamps, so Generate reads a legal value as soon as
                    // the field ends editing.
                    TextField("", value: Binding(
                        get: { steps },
                        set: { typed in
                            let clamped = model.clampedSteps(typed)
                            if clamped != steps || typed != clamped {
                                steps = clamped
                            }
                        }
                    ), format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                }
                .accessibilityLabel("Steps")
                .accessibilityValue("\(steps)")
                .accessibilityHint("Number of denoising iterations")
            }

            Divider().frame(height: 44)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    Text("Seed").font(.caption2).fontWeight(.medium).foregroundStyle(.secondary)
                    InfoButton(title: "Random Seed", description: seedInfo)
                }
                SeedField(seed: $seed)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The seed field, with a dice that rolls a seed to keep and a Random toggle (a new
/// seed each run). Typing -1 turns Random on once the field commits.
struct SeedField: View {
    @Binding var seed: Int
    /// What the field shows while editing; `seed` is written only on commit.
    @State private var draft: Int?

    var body: some View {
        HStack(spacing: 4) {
            // The setter commits: a non-String field writes its binding on Return or
            // when editing ends, which `makeFirstResponder(nil)` does synchronously,
            // so Generate reads the typed seed. An empty field arrives as nil: Random.
            TextField("Random", value: Binding(
                get: { draft },
                set: { typed in
                    let new = SeedValue.stored(typed)
                    if new != seed {
                        seed = new
                    }
                    draft = SeedValue.shown(new)
                }
            ), format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .frame(width: 100)
                .accessibilityLabel("Seed")
                .onAppear { draft = SeedValue.shown(seed) }
                .onChange(of: seed) { draft = SeedValue.shown(seed) }
            Button {
                seed = SeedValue.rolled()
            } label: {
                Image(systemName: "dice").font(.caption)
            }
            .buttonStyle(.iconButton)
            .iconLabel("Roll Seed", help: "Pick a random seed and keep it")
            Toggle(isOn: Binding(
                get: { SeedValue.isRandom(seed) },
                set: { seed = $0 ? SeedValue.random : SeedValue.rolled() }
            )) {
                Image(systemName: "shuffle").font(.caption)
                    .selectionChip(isOn: SeedValue.isRandom(seed), in: RoundedRectangle(cornerRadius: IconButtonMetrics.cornerRadius))
            }
            .toggleStyle(.button)
            .buttonStyle(.iconButton)
            .iconLabel("Random Seed", help: "A new seed for every image")
            .accessibilitySelected(SeedValue.isRandom(seed))
        }
    }
}
