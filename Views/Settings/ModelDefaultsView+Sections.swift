import SwiftUI

// MARK: - Shared form sections
//
// The sections several per-model forms show the same way: the canvas, the
// reset button, guidance, and the ComfyUI model files.

/// One ComfyUI model's three server files, or the placeholders a form shows for them.
struct ComfyModelFiles {
    let unet: String
    let clip: String
    let vae: String
}

extension ModelDefaultsView {
    static let canvasFallbackNote = "Falls back to the global default size in Generation if not overridden here."

    /// The footer under a ComfyUI family's server files, with `extra` as its middle sentence.
    static func comfyFilesFooterText(_ extra: String? = nil) -> String {
        [
            "Runs on the remote box using these files.",
            extra,
            "Local mflux and this config are saved independently, so switching back never loses either.",
        ].compactMap(\.self).joined(separator: " ")
    }

    /// The width and height overrides.
    func canvasSection(model: FluxModelVariant, defaults d: ModelDefaults, note: String = canvasFallbackNote) -> some View {
        Section {
            widthPicker(model: model, defaults: d)
            heightPicker(model: model, defaults: d)
        } header: {
            Text("Canvas")
        } footer: {
            Text(note).font(.caption).foregroundStyle(.tertiary)
        }
    }

    /// Clears every override `model` has.
    func resetSection(model: FluxModelVariant) -> some View {
        resetSection(name: model.displayName) {
            settings.updateDefaults(ModelDefaults(), for: model)
        }
    }

    func resetSection(name: String, reset: @escaping () -> Void) -> some View {
        Section {
            Button("Reset to Defaults", role: .destructive, action: reset)
                .foregroundStyle(.red)
                .accessibilityLabel("Reset \(name) to built-in defaults")
        }
    }

    /// The guidance slider, or a note where a distilled model fixes it at 1.0.
    @ViewBuilder
    func guidanceRow(model: FluxModelVariant, current: Double?) -> some View {
        if !model.isDistilled {
            guidancePicker(model: model, current: current)
        } else {
            LabeledContent("Guidance") {
                Text("Fixed at 1.0 (distilled)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    /// The UNet, CLIP and VAE rows. `key` selects the settings slot: the family
    /// id for a one-model family, the variant's `rawValue` for FLUX.2's per-variant rows.
    @ViewBuilder
    func comfyModelFileRows(models: ComfyModelStore, placeholders files: ComfyModelFiles, key: String) -> some View {
        comfyFileRow("UNet model", \.comfyUNet, options: models.unets, placeholder: files.unet, key: key)
        comfyFileRow("CLIP encoder", \.comfyClip, options: models.clips, placeholder: files.clip, key: key)
        comfyFileRow("VAE", \.comfyVae, options: models.vaes, placeholder: files.vae, key: key)
    }

    /// The footer under a ComfyUI family's server files.
    func comfyFilesFooter(_ extra: String? = nil) -> some View {
        Text(Self.comfyFilesFooterText(extra))
            .font(.caption).foregroundStyle(.tertiary)
    }

    /// Replaces the mflux rows while a family runs on ComfyUI, which takes them per job from the panel.
    func comfyPerJobNote(panel: String, sendsLoras: Bool = true) -> some View {
        Text(
            "\(sendsLoras ? "Steps, guidance, and LoRAs are" : "Steps and guidance are") sent to the server per job "
                + "from the \(panel) params panel — they don't apply on the mflux side here."
        )
        .font(.caption).foregroundStyle(.secondary)
    }
}
