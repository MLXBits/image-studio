import SwiftUI

// MARK: - Generic per-model form body
//
// Shared form covering every FLUX variant via the field builders in
// `ModelDefaultsView+Fields`. Models whose options diverge (e.g. Ideogram 4)
// get their own `ModelDefaultsView+<Model>Form.swift`.

extension ModelDefaultsView {
    func formContent(model: FluxModelVariant) -> some View {
        Form {
            localRunSection(model: model)
            resetSection(model: model)
        }
        .formStyle(.grouped)
        .id(model) // force re-render when model changes
    }
}
