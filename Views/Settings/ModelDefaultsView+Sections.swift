import SwiftUI

// MARK: - Shared form sections
//
// The sections several per-model forms show the same way: the local run, the
// reset button, and the ComfyUI model files.

/// One ComfyUI model's three server files, or the placeholders a form shows for them.
struct ComfyModelFiles {
    let unet: String
    let clip: String
    let vae: String
}

extension ModelDefaultsView {
    /// The footer under a ComfyUI family's server files, with `extra` as its middle sentence.
    static func comfyFilesFooterText(_ extra: String? = nil) -> String {
        [
            "Runs on the remote box using these files.",
            extra,
            "Local mflux and this config are saved independently, so switching back never loses either.",
        ].compactMap(\.self).joined(separator: " ")
    }

    /// How `model` runs on this Mac: where its weights come from, and Low RAM
    /// mode. A form's starting values are in code, not here (HIG-W9-01).
    func localRunSection(model: FluxModelVariant, source: Bool = true, lowRam: Bool = true) -> some View {
        let d = settings.defaults(for: model)
        return Section {
            if source {
                modelRepoField(model: model, current: d.modelRepoOverride)
            }
            if lowRam {
                lowRamToggle(model: model, current: d.lowRam)
            }
        } header: {
            Text("On This Mac")
        }
    }

    /// Clears every override `model` has.
    func resetSection(model: FluxModelVariant) -> some View {
        resetSection(name: model.displayName) {
            settings.updateDefaults(ModelDefaults(), for: model)
        }
    }

    func resetSection(name: String, reset: @escaping () -> Void) -> some View {
        ResetDefaultsSection(name: name, reset: reset)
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
    }

    /// Replaces the local rows while a family runs on ComfyUI.
    func comfyRunsRemotelyNote(hasModelSource: Bool = true) -> some View {
        Section {
            Group {
                if hasModelSource {
                    Text("Runs on the server, so the model source and Low RAM mode don't apply.")
                } else {
                    Text("Runs on the server, so Low RAM mode doesn't apply.")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        } header: {
            Text("On This Mac")
        }
    }
}

/// The Reset to Defaults button at the foot of a model's settings. It asks first
/// and says what goes, since the overrides can't be got back (HIG-W9-06).
private struct ResetDefaultsSection: View {
    let name: String
    let reset: () -> Void

    @State private var confirming = false

    var body: some View {
        Section {
            Button("Reset to Defaults…", role: .destructive) { confirming = true }
                .accessibilityLabel("Reset \(name) to built-in defaults")
                .confirmationDialog("Reset \(name) to its defaults?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Reset", role: .destructive, action: reset)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("""
                    The settings on this page go back to the built-in values for \(name). \
                    The backend choice and other models keep their settings.
                    """)
                }
        }
    }
}
