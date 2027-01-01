import SwiftUI

// MARK: - SeedVR2 defaults form body
//
// SeedVR2 is an upscale *action*, not a picker-selectable generative model, so it
// has no per-model ModelDefaults record. These controls bind directly to the
// AppSettings scalar fields that seed the Upscale sheet (`seedVR2*`).

extension ModelDefaultsView {
    /// The heading of an upscaler's form.
    func upscalerHeader(_ upscaler: ModelFamily) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(upscaler.displayName).font(.headline)
            Label("Diffusion upscaler", systemImage: "arrow.up.left.and.arrow.down.right")
                .font(.caption).foregroundStyle(.secondary)
            Text(
                "Prompt-free super-resolution applied to gallery images via the "
                    + "Upscale action. These are the defaults the Upscale sheet opens with."
            )
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
    }

    func seedVR2FormContent(models: ComfyModelStore) -> some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 0) {
            upscalerHeader(.seedvr2)
            Divider()
            seedVR2Form(settings: settings, models: models)
        }
    }

    private func seedVR2Form(settings: AppSettings, models: ComfyModelStore) -> some View {
        @Bindable var settings = settings
        let remote = settings.comfyBackendEnabled[ModelFamily.seedvr2.id] == true
        return Form {
            comfyBackendPicker(family: .seedvr2)

            if remote {
                Section {
                    comfyServerRow(models: models)
                    seedVR2ServerFile(label: "3B", models: models, is7B: false)
                    seedVR2ServerFile(label: "7B", models: models, is7B: true)
                } footer: {
                    Text(
                        "Runs on ComfyUI's built-in SeedVR2 nodes, with model files picked from the server. Scale, softness, "
                            + "model size and seed carry over unchanged; quantize doesn't apply, since the server file sets the precision."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Upscale Defaults") {
                Picker("Model", selection: $settings.seedVR2Use7B) {
                    Text("3B — fast").tag(false)
                    Text("7B — quality").tag(true)
                }
                Picker("Quantize", selection: $settings.seedVR2Quantize) {
                    Text("None").tag(0)
                    Text("8-bit").tag(8)
                    Text("4-bit").tag(4)
                }
                .disabled(remote)
                Picker("Scale", selection: $settings.seedVR2Scale) {
                    Text("2×").tag(2)
                    Text("3×").tag(3)
                    Text("4×").tag(4)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Softness")
                        Spacer()
                        SliderValueField(
                            value: $settings.seedVR2Softness, range: 0 ... 1, step: 0.05, fractionDigits: 2, label: "Softness value"
                        )
                    }
                    Slider(value: $settings.seedVR2Softness, in: 0 ... 1, step: 0.05)
                        .accessibilityLabel("Softness")
                }
            }

            resetSection(name: "SeedVR2") {
                settings.seedVR2Use7B = false
                settings.seedVR2Quantize = 8
                settings.seedVR2Scale = 2
                settings.seedVR2Softness = 0.0
            }
        }
        .formStyle(.grouped)
    }

    /// Which server file a remote upscale at this size would load, from the discovered loader options.
    private func seedVR2ServerFile(label: LocalizedStringResource, models: ComfyModelStore, is7B: Bool) -> some View {
        upscalerServerFile(
            label, file: ComfyUIClient.pickSeedVR2Files(unets: models.unets, vaes: models.vaes, is7B: is7B)?.unet, models: models
        )
    }

    /// The server file an upscale would load, or that the server has none once its lists are in.
    func upscalerServerFile(_ label: LocalizedStringResource, file: String?, models: ComfyModelStore) -> some View {
        LabeledContent {
            if let file {
                Text(file).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            } else if case .loaded = models.status {
                StatusLabel("Not found on server", role: .error)
            } else {
                Text("—").font(.caption).foregroundStyle(.secondary)
            }
        } label: {
            Text(label)
        }
    }
}
