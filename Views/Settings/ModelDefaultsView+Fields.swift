import AppKit
import SwiftUI

// MARK: - Field builders
// All use LabeledContent so the Form's grouped style aligns labels left and controls right.
// Reset (×) sits to the left of the control so the primary control stays at the trailing edge.

extension ModelDefaultsView {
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
        .accessibilityLabel("Low RAM mode for \(model.displayName)")
        .accessibilityHint("Streams transformer blocks from disk to reduce peak memory")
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
