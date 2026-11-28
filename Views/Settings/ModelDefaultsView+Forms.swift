import SwiftUI

// MARK: - Generic per-model form body
//
// Shared form covering every FLUX variant via the field builders in
// `ModelDefaultsView+Fields`. Models whose options diverge (e.g. Ideogram 4)
// get their own `ModelDefaultsView+<Model>Form.swift`.

extension ModelDefaultsView {
    func formContent(model: FluxModelVariant, defaults d: ModelDefaults) -> some View {
        Form {
            Section("Generation") {
                stepsPicker(model: model, current: d.steps)
                guidanceRow(model: model, current: d.guidance)
                quantizePicker(model: model, current: d.quantize)
                modelRepoField(model: model, current: d.modelRepoOverride)
                lowRamToggle(model: model, current: d.lowRam)
            }

            if model.supportsNegativePrompt {
                Section {
                    negativePromptField(model: model, current: d.negativePrompt)
                } header: {
                    Text("Negative Prompt")
                }
            }

            canvasSection(model: model, defaults: d)
            resetSection(model: model)
        }
        .formStyle(.grouped)
        .id(model) // force re-render when model changes
    }
}
