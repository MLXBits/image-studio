import SwiftUI

// MARK: - Z-Image per-model form body
//
// Z-Image is text-to-image (+ img2img). Its only setting is the model source:
// steps, guidance, precision and size are the panel's, and there is no low-RAM
// streaming, so that row is intentionally absent.

extension ModelDefaultsView {
    func zimageFormContent(model: FluxModelVariant) -> some View {
        Form {
            localRunSection(model: model, lowRam: false)
            resetSection(model: model)
        }
        .formStyle(.grouped)
        .id(model)
    }
}
