import SwiftUI

// MARK: - Qwen-Image 2.1 per-model form body
//
// Qwen-Image 2.1 Turbo is guidance-free, and each precision is its own published
// repo, so the form has no guidance and no model-source override.

extension ModelDefaultsView {
    /// The ComfyUI template's own file names, shown until the server's are picked.
    private static let qwen21Files = ComfyModelFiles(
        unet: "qwen_image_2.1_turbo_int8_convrot.safetensors", clip: "qwen3vl_8b_int8_convrot.safetensors",
        vae: "qwen_image_2.1_vae_bf16.safetensors"
    )

    func qwen21FormContent(models: ComfyModelStore) -> some View {
        let model = FluxModelVariant.qwen21Turbo
        let d = settings.defaults(for: model)
        let key = ModelFamily.qwen21.id
        return Form {
            comfyBackendPicker(family: .qwen21)

            if settings.comfyBackendEnabled[key] == true {
                Section {
                    comfyServerRow(models: models)

                    comfyModelFileRows(models: models, placeholders: Self.qwen21Files, key: key)
                    comfyFileRow(
                        "Prompt enhancer CLIP", \.comfyClip, options: models.clips,
                        placeholder: "qwen3.5_9b_qwen_image_2.1_pe_i2i.int8_convrot.safetensors", key: Qwen21RunnerSpec.enhancerClipKey
                    )
                } footer: {
                    comfyFilesFooter("The enhancer CLIP is only loaded for jobs with Enhance prompt on. ")
                }
            }

            Section {
                stepsPicker(model: model, current: d.steps)
                quantizePicker(model: model, current: d.quantize)
                lowRamToggle(model: model, current: d.lowRam)
            } footer: {
                Text("BF16, Q8 and Q4 each download their own mflux-community repo the first time they're used.")
                    .font(.caption).foregroundStyle(.tertiary)
            }

            canvasSection(
                model: model, defaults: d,
                note: "Generate mode's size. Edit mode sizes from the last reference unless you turn that off in the panel."
            )
            resetSection(model: model)
        }
        .formStyle(.grouped)
        .id(model)
    }
}
