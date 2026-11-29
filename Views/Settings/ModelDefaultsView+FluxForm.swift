import SwiftUI

// MARK: - FLUX.2 and FLUX 3 per-model form body
//
// The FLUX.2 Klein and FLUX 3 Klein variants share one `.flux` family and one
// ComfyUI backend toggle (`comfyBackendEnabled[ModelFamily.flux.id]` — the same
// key `JobRunner.makeComfyTarget` gates on), but each variant routes its own
// UNet/CLIP/VAE filenames (`comfyUNet/Clip/Vae[variant.rawValue]`, read by
// `FluxRunnerSpec.comfyGraph`). Both FLUX 3 variants also share the prompt
// upsampler's CLIP (`comfyClip[FluxRunnerSpec.flux3UpsamplerClipKey]`).

private extension ComfyModelFiles {
    /// The t2i template's baked-in filenames for each FLUX.2 and FLUX 3 variant — placeholder hints
    /// for the file rows (the user's server files may differ; the picker falls back to free text when
    /// nothing is discovered).
    static func flux(_ variant: FluxModelVariant) -> Self {
        switch variant {
        case .flux2Klein4B:
            Self(unet: "flux-2-klein-4b.safetensors", clip: "qwen_3_4b.safetensors", vae: "flux2-vae.safetensors")
        case .flux2Klein9B:
            Self(
                unet: "flux-2-klein-9b-fp8.safetensors",
                clip: "qwen_3_8b_fp8mixed.safetensors",
                vae: "full_encoder_small_decoder.safetensors"
            )
        case .flux2KleinBase4B:
            Self(unet: "flux-2-klein-base-4b.safetensors", clip: "qwen_3_4b.safetensors", vae: "flux2-vae.safetensors")
        case .flux2KleinBase9B:
            Self(
                unet: "flux-2-klein-base-9b-fp8.safetensors",
                clip: "qwen_3_8b_fp8mixed.safetensors",
                vae: "full_encoder_small_decoder.safetensors"
            )
        case .flux3Klein:
            Self(
                unet: "flux3-image-klein-int8-convrot.safetensors",
                clip: "qwen3vl_4b_int8_convrot.safetensors",
                vae: "flux2-vae.safetensors"
            )
        case .flux3KleinBase:
            Self(
                unet: "flux3-image-klein-base-int8-convrot.safetensors",
                clip: "qwen3vl_4b_int8_convrot.safetensors",
                vae: "flux2-vae.safetensors"
            )
        default:
            Self(unet: "", clip: "", vae: "")
        }
    }
}

extension ModelDefaultsView {
    /// Whether a FLUX variant's form shows its mflux rows: it does unless jobs for it run on ComfyUI. The
    /// backend is one family toggle, but a variant without all its server files still runs locally.
    static func showsMfluxRows(_ model: FluxModelVariant, settings: AppSettings) -> Bool {
        !settings.runsOnComfy(model)
    }

    func fluxComfyFormContent(model: FluxModelVariant, defaults d: ModelDefaults, models: ComfyModelStore) -> some View {
        let remote = settings.comfyBackendEnabled[ModelFamily.flux.id] == true
        return Form {
            comfyBackendPicker(family: .flux)

            if remote {
                Section {
                    comfyServerRow(models: models)
                } footer: {
                    comfyFilesFooter()
                }
                Section {
                    comfyModelFileRows(models: models, placeholders: .flux(model), key: model.rawValue)
                } header: {
                    Text(model.displayName)
                } footer: {
                    if !fluxFilesComplete(model) {
                        Label(
                            "Remote routing stays off until all three files are set for this variant.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }
                if model.isFlux3 {
                    Section {
                        comfyFileRow(
                            "Upsampler CLIP", \.comfyClip, options: models.clips,
                            placeholder: "qwen3.5_9b_flux3_prompt_upsampler_w4a8.safetensors",
                            key: FluxRunnerSpec.flux3UpsamplerClipKey
                        )
                    } header: {
                        Text("Prompt upsampler")
                    } footer: {
                        Text("Needed only for Upsample prompt. Both FLUX 3 models share it.")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }

            Section {
                if Self.showsMfluxRows(model, settings: settings) {
                    stepsPicker(model: model, current: d.steps)
                    guidanceRow(model: model, current: d.guidance)
                    quantizePicker(model: model, current: d.quantize)
                    modelRepoField(model: model, current: d.modelRepoOverride)
                    lowRamToggle(model: model, current: d.lowRam)
                } else {
                    // FLUX 3 sends no LoRAs yet, on either backend.
                    comfyPerJobNote(panel: "FLUX", sendsLoras: !model.isFlux3)
                }
            }

            canvasSection(model: model, defaults: d)
            resetSection(model: model)
        }
        .formStyle(.grouped)
        .id(model) // force re-render when model changes
    }

    /// True when all three remote model files (UNet/CLIP/VAE) are stored for this variant —
    /// the same three `FluxRunnerSpec.comfyGraph` gates on before routing a job to ComfyUI.
    private func fluxFilesComplete(_ model: FluxModelVariant) -> Bool {
        !((settings.comfyUNet[model.rawValue] ?? "").isEmpty
            || (settings.comfyClip[model.rawValue] ?? "").isEmpty
            || (settings.comfyVae[model.rawValue] ?? "").isEmpty)
    }
}
