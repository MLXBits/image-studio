import SwiftUI

/// Kandinsky ImageSR's form. Like SeedVR2's, it binds to the ``AppSettings`` values
/// the Upscale sheet opens with.
extension ModelDefaultsView {
    func kandinskyFormContent(models: ComfyModelStore) -> some View {
        @Bindable var settings = settings
        let remote = settings.comfyBackendEnabled[ModelFamily.kandinsky.id] == true
        return VStack(alignment: .leading, spacing: 0) {
            upscalerHeader(.kandinsky)
            Divider()
            Form {
                comfyBackendPicker(family: .kandinsky)

                if remote {
                    let files = ComfyUIClient.pickKandinskyFiles(unets: models.unets, vaes: models.vaes)
                    Section {
                        comfyServerRow(models: models)
                        upscalerServerFile("4B", file: files?.unet, models: models)
                        upscalerServerFile("VAE", file: files?.vae, models: models)
                    } footer: {
                        Text("""
                        Runs on ComfyUI's built-in Kandinsky ImageSR nodes (ComfyUI 0.50 or later), with model files \
                        picked from the server. Scale and creativity carry over unchanged. The server runs the 4B only, \
                        and its file sets the precision.
                        """)
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("Upscale Defaults") {
                    KandinskyModelPicker(isFlash: $settings.kandinskyUseFlash).disabled(remote)
                    KandinskyPrecisionPicker(quantize: $settings.kandinskyQuantize).disabled(remote)
                    KandinskyScalePicker(scale: $settings.kandinskyScale)
                    KandinskyCreativitySlider(creativity: $settings.kandinskyCreativity)
                }

                resetSection(name: Terms.kandinsky) {
                    settings.kandinskyUseFlash = false
                    settings.kandinskyQuantize = 8
                    settings.kandinskyScale = 2
                    settings.kandinskyCreativity = KandinskyModel.defaultCreativity
                }
            }
            .formStyle(.grouped)
        }
    }
}
