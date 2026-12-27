import SwiftUI

// MARK: - Qwen-Image 2.1 per-model form body
//
// Each Qwen-Image 2.1 precision is its own published repo, so the form has no
// model-source override: only the backend, the ComfyUI files and Low RAM mode.

extension ModelDefaultsView {
    /// The ComfyUI template's own file names, shown until the server's are picked.
    private static let qwen21Files = ComfyModelFiles(
        unet: "qwen_image_2.1_turbo_int8_convrot.safetensors", clip: "qwen3vl_8b_int8_convrot.safetensors",
        vae: "qwen_image_2.1_vae_bf16.safetensors"
    )

    func qwen21FormContent(models: ComfyModelStore) -> some View {
        let model = FluxModelVariant.qwen21Turbo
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
                    comfyFilesFooter("The enhancer CLIP is only loaded for jobs with Enhance prompt on.")
                }
            }

            // A server without a URL or a model file still runs jobs here, so Low RAM stays.
            if settings.runsOnComfy(model) {
                comfyRunsRemotelyNote(hasModelSource: false)
            } else {
                localRunSection(model: model, source: false)
            }
            resetSection(model: model)
        }
        .formStyle(.grouped)
        .id(model)
    }
}
