import SwiftUI

// MARK: - Ideogram 4 default form
//
// Ideogram 4's options (CFG truncation, strict caption validation) diverge from
// the generic FLUX form, so it lives in its own form built from the shared rows
// in `ModelDefaultsView+Rows`. Its preset, precision and size are the panel's.
// New special models should follow this template: one
// `ModelDefaultsView+<Model>Form.swift` file per model.

extension ModelDefaultsView {
    func ideogram4FormContent() -> some View {
        Form {
            ideogramGenerationSection()
            ideogramResetSection()
        }
        .formStyle(.grouped)
        .id(FluxModelVariant.ideogram4)
    }

    @ViewBuilder
    private func ideogramGenerationSection() -> some View {
        // Repo + CFG keep explicit bindings: their `nil` carries meaning
        // ("use mflux default" / "full CFG"), so it can't go through the
        // default-substituting `settingsBinding` helper.
        let repoBinding = Binding<String>(
            get: { settings.ideogram4ModelRepoOverride ?? "" },
            set: { settings.ideogram4ModelRepoOverride = $0.isEmpty ? nil : $0 }
        )
        let cfgEndBinding = Binding<Double>(
            get: { settings.ideogram4CfgEnd ?? 1.0 },
            set: { settings.ideogram4CfgEnd = $0 >= 1.0 ? nil : $0 }
        )
        Section("Generation") {
            ModelSourceField(
                repo: repoBinding,
                placeholder: "mflux-community/ideogram-4-mflux-bf16",
                infoTitle: "Model source override",
                infoDescription: String(localized: """
                \(Terms.huggingFace) repo ID or absolute local path to Ideogram 4 weights. Leave empty to use \
                the mflux-community repo for the precision.
                """, comment: "Info popover: the Ideogram 4 model source override")
            ) { Task { await browseModelDir(binding: repoBinding) } }

            InfoToggleRow(
                title: "Low RAM mode",
                isOn: settingsBinding(\.ideogram4LowRam),
                infoTitle: "Low RAM mode",
                infoDescription: "Streams transformer blocks from disk during generation to reduce"
                    + " peak memory, at a small speed cost. Enable on machines with limited RAM."
            )

            InfoToggleRow(
                title: "Strict caption validation",
                isOn: settingsBinding(\.ideogram4StrictValidation),
                infoTitle: "Strict caption validation",
                infoDescription: String(
                    localized: """
                    Stops a run whose caption doesn't follow Ideogram's caption format, instead of \
                    quietly fixing it. Useful when you hand-edit or paste caption JSON.
                    """,
                    comment: "Info text for the Strict caption validation setting"
                )
            )

            InfoSliderRow(
                title: "CFG truncation",
                value: cfgEndBinding,
                range: 0.3 ... 1.0,
                step: 0.05,
                isPercent: true,
                infoTitle: String(localized: "CFG truncation", comment: "Info title for the CFG truncation setting"),
                infoDescription: String(
                    localized: """
                    Applies guidance (CFG) only for this share of the steps, then finishes the rest \
                    faster without it. Guidance shapes mostly the early steps, so 60% usually looks \
                    the same as full guidance and saves about 40% of the extra work. 100% is Off: \
                    it applies guidance on every step.
                    """,
                    comment: "Info text for the CFG truncation setting"
                )
            )
        }
    }

    private func ideogramResetSection() -> some View {
        resetSection(name: "Ideogram 4") { resetIdeogramDefaults() }
    }

    private func resetIdeogramDefaults() {
        settings.ideogram4ModelRepoOverride = nil
        settings.ideogram4LowRam = false
        settings.ideogram4StrictValidation = false
        settings.ideogram4CfgEnd = nil
    }
}
