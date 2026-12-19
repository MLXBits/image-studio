import AppKit
import SwiftUI

// MARK: - Field builders
// All use LabeledContent so the Form's grouped style aligns labels left and controls right.
// Reset (×) sits to the left of the control so the primary control stays at the trailing edge.

extension ModelDefaultsView {
    func stepsPicker(model: FluxModelVariant, current: Int?) -> some View {
        let bound = Binding<Int>(
            get: { current ?? model.defaultSteps },
            set: { newVal in
                // TextField writes at end-editing even when nothing changed; a write makes an override.
                guard newVal != (current ?? model.defaultSteps) else { return }
                var d = settings.defaults(for: model); d.steps = newVal
                settings.updateDefaults(d, for: model)
            }
        )
        return LabeledContent("Steps") {
            HStack(spacing: 6) {
                if current != nil {
                    resetButton { var d = settings.defaults(for: model); d.steps = nil; settings.updateDefaults(d, for: model) }
                }
                TextField("", value: bound, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .commitsOnFocusLoss {
                        // Write only a changed value: any write makes a per-model override.
                        let clamped = model.clampedSteps(bound.wrappedValue)
                        if clamped != bound.wrappedValue {
                            bound.wrappedValue = clamped
                        }
                    }
                Stepper("", value: bound, in: 1 ... model.maxSteps).labelsHidden()
            }
        }
        .accessibilityLabel("Default steps for \(model.displayName)")
    }

    func guidancePicker(model: FluxModelVariant, current: Double?) -> some View {
        let bound = Binding<Double>(
            get: { current ?? model.defaultGuidance },
            set: { newVal in
                guard newVal != (current ?? model.defaultGuidance) else { return }
                var d = settings.defaults(for: model); d.guidance = newVal
                settings.updateDefaults(d, for: model)
            }
        )
        return LabeledContent("Guidance") {
            HStack(spacing: 6) {
                if current != nil {
                    resetButton { var d = settings.defaults(for: model); d.guidance = nil; settings.updateDefaults(d, for: model) }
                }
                Slider(value: bound, in: 1.0 ... 15.0)
                    .frame(minWidth: 80)
                SliderValueField(value: bound, range: 1.0 ... 15.0, fractionDigits: 1, label: "Default guidance value")
            }
        }
        .accessibilityLabel("Default guidance for \(model.displayName)")
    }

    func quantizePicker(model: FluxModelVariant, current: Int?) -> some View {
        let bound = Binding<Int>(
            get: { current ?? model.recommendedQuantize },
            set: { newVal in
                guard newVal != (current ?? model.recommendedQuantize) else { return }
                var d = settings.defaults(for: model); d.quantize = newVal
                settings.updateDefaults(d, for: model)
            }
        )
        return LabeledContent("Quantization") {
            HStack(spacing: 6) {
                if current != nil {
                    resetButton { var d = settings.defaults(for: model); d.quantize = nil; settings.updateDefaults(d, for: model) }
                }
                Picker("", selection: bound) {
                    Text("BF16").tag(0)
                    Text("Q8").tag(8)
                    Text("Q4").tag(4)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 80)
            }
        }
        .accessibilityLabel("Default quantization for \(model.displayName)")
    }

    func modelRepoField(model: FluxModelVariant, current: String?) -> some View {
        let bound = Binding<String>(
            get: { current ?? "" },
            set: { newVal in
                guard newVal != (current ?? "") else { return }
                var d = settings.defaults(for: model)
                d.modelRepoOverride = newVal.isEmpty ? nil : newVal
                settings.updateDefaults(d, for: model)
            }
        )
        return VStack(alignment: .trailing, spacing: 2) {
            LabeledContent("Model source") {
                HStack(spacing: 6) {
                    if current != nil {
                        resetButton {
                            var d = settings.defaults(for: model)
                            d.modelRepoOverride = nil
                            settings.updateDefaults(d, for: model)
                        }
                    }
                    TextField("org/repo or /path/to/weights", text: bound)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .onSubmit {
                            let trimmed = bound.wrappedValue.trimmingCharacters(in: .whitespaces)
                            bound.wrappedValue = trimmed
                        }
                    Button("Browse…") { Task { await browseModelDir(binding: bound) } }
                    InfoButton(
                        title: "Model source override",
                        description: String(localized: """
                        \(Terms.huggingFace) repo ID (e.g. mlx-community/flux2-klein-9b-8bit) or absolute local \
                        path. When set, replaces the mflux default for this model. The --quantize flag is not \
                        passed — the repo's own weight metadata is used.
                        """, comment: "Info popover: the model source override")
                    )
                }
            }
            .accessibilityLabel("Model source override for \(model.displayName)")
            GrantHint(path: current ?? "")
        }
    }

    func lowRamToggle(model: FluxModelVariant, current: Bool?) -> some View {
        let bound = Binding<Bool>(
            get: { current ?? false },
            set: { newVal in
                var d = settings.defaults(for: model); d.lowRam = newVal
                settings.updateDefaults(d, for: model)
            }
        )
        return LabeledContent("Low RAM mode") {
            HStack(spacing: 6) {
                if current != nil {
                    resetButton { var d = settings.defaults(for: model); d.lowRam = nil; settings.updateDefaults(d, for: model) }
                }
                Toggle("", isOn: bound).labelsHidden()
            }
        }
        .accessibilityLabel("Default low RAM mode for \(model.displayName)")
        .accessibilityHint("Streams transformer blocks from disk to reduce peak memory")
    }

    func negativePromptField(model: FluxModelVariant, current: String?) -> some View {
        let bound = Binding<String>(
            get: { current ?? "" },
            set: { newVal in
                guard newVal != (current ?? "") else { return }
                var d = settings.defaults(for: model)
                d.negativePrompt = newVal.isEmpty ? nil : newVal
                settings.updateDefaults(d, for: model)
            }
        )
        return HStack(alignment: .top) {
            TextEditor(text: bound)
                .font(.caption)
                .frame(minHeight: 60)
                .accessibilityLabel("Default negative prompt for \(model.displayName)")
                .accessibilityHint("Applied automatically when this model is selected")
            if current != nil {
                resetButton { var d = settings.defaults(for: model); d.negativePrompt = nil; settings.updateDefaults(d, for: model) }
            }
        }
    }

    /// The default-width row. Limited by the model's own constraints, including its
    /// area cap against the saved height.
    func widthPicker(model: FluxModelVariant, defaults d: ModelDefaults) -> some View {
        dimensionRow(
            label: "Width", model: model, current: d.width, other: d.height,
            set: { var d = settings.defaults(for: model); d.width = $0; settings.updateDefaults(d, for: model) },
            reset: { var d = settings.defaults(for: model); d.width = nil; settings.updateDefaults(d, for: model) }
        )
    }

    /// The default-height row; see ``widthPicker(model:defaults:)``.
    func heightPicker(model: FluxModelVariant, defaults d: ModelDefaults) -> some View {
        dimensionRow(
            label: "Height", model: model, current: d.height, other: d.width,
            set: { var d = settings.defaults(for: model); d.height = $0; settings.updateDefaults(d, for: model) },
            reset: { var d = settings.defaults(for: model); d.height = nil; settings.updateDefaults(d, for: model) }
        )
    }

    // swiftlint:disable:next function_parameter_count
    private func dimensionRow(
        label: String, model: FluxModelVariant, current: Int?, other: Int?,
        set: @escaping (Int) -> Void,
        reset: @escaping () -> Void
    ) -> some View {
        let constraints = model.dimensionConstraints
        // An unset side resolves to 1024 (``ModelDefaults/resolved(for:)``).
        let value = current ?? 1024
        let otherSide = other ?? 1024
        let bound = Binding<Int>(
            get: { value },
            set: { typed in
                let fitted = constraints.fitSide(typed, other: otherSide)
                guard fitted != value else { return }
                set(fitted)
            }
        )
        return HStack {
            DimensionSliderRow(
                label: label, value: bound, range: constraints.range, step: constraints.step,
                // A saved value over the cap stays reachable, as in the params panel.
                limit: max(constraints.maxSide(other: otherSide), value)
            )
            if current != nil {
                resetButton(reset)
            }
        }
        .accessibilityLabel("Default \(label.lowercased()) for \(model.displayName)")
    }

    func browseModelDir(binding: Binding<String>) async {
        if let path = await GrantingPanel.chooseFolder(title: "Select Model Directory", access: settings.fileAccess) {
            binding.wrappedValue = path
        }
    }

    /// A small × button to clear an override back to the model default
    func resetButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: Symbol.clear)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.iconButtonCompact)
        .help("Reset to built-in default")
        .accessibilityLabel("Reset to built-in default")
    }
}
