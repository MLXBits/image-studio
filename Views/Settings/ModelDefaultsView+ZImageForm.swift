import SwiftUI

// MARK: - Z-Image per-model form body
//
// Z-Image is text-to-image (+ img2img). It exposes only the controls the
// `mflux-generate-z-image[-turbo]` CLIs backstop: steps, guidance (base only),
// quantize, model source, and canvas. The distilled Turbo variant is
// guidance-free, so its guidance row is omitted. There is no low-RAM streaming,
// so that row is intentionally absent.

extension ModelDefaultsView {
    func zimageFormContent(model: FluxModelVariant) -> some View {
        let d = settings.defaults(for: model)
        return Form {
            Section("Generation") {
                stepsPicker(model: model, current: d.steps)
                if !model.isZImageTurbo {
                    guidancePicker(model: model, current: d.guidance)
                }
                quantizePicker(model: model, current: d.quantize)
                modelRepoField(model: model, current: d.modelRepoOverride)
            }

            canvasSection(model: model, defaults: d)
            resetSection(model: model)
        }
        .formStyle(.grouped)
        .id(model)
    }
}
