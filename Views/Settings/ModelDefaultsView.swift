import SwiftUI

/// Per-model settings form. Shows inside the Settings "Models" tab.
///
/// The form bodies live in `ModelDefaultsView+Forms` and the reusable field
/// builders in `ModelDefaultsView+Fields`; both reach `settings` (internal here)
/// and the shared helpers. Downloads and removal live in the Models window.
struct ModelDefaultsView: View {
    /// Sidebar selection: a generative FLUX/Ideogram/Krea model, or an
    /// upscaler (which isn't a ``FluxModelVariant``).
    enum Selection: Hashable {
        case model(FluxModelVariant)
        case seedVR2
        case kandinsky
    }

    @Environment(AppSettings.self) var settings
    @Environment(ModelManagerRouter.self) private var router
    @Environment(\.openWindow) private var openWindow
    @State private var selection: Selection = .model(.builtIn[0])

    /// The selected FLUX model, or the first built-in as a placeholder while the
    /// upscaler's row is selected (its form doesn't read this).
    private var selectedModel: FluxModelVariant {
        if case let .model(model) = selection {
            return model
        }
        return .builtIn[0]
    }

    /// Discovered ComfyUI model lists, bound to the remote-capable forms. Owned by ``SettingsView``, which shares it with the LoRAs tab.
    @Environment(ComfyModelStore.self) private var comfyModels
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        HStack(spacing: 0) {
            // Left: model list
            modelList
                .frame(width: 160)
            Divider()
            // Right: settings for selected model
            modelForm
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: settings.comfyURL) { _, newURL in
            let trimmed = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                comfyModels.cancel()
            } else {
                comfyModels.refresh(baseURL: trimmed)
            }
        }
        .onChange(of: settings.comfyBackendEnabled) { _, _ in
            let trimmed = settings.comfyURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                comfyModels.cancel()
            } else {
                comfyModels.refresh(baseURL: trimmed)
            }
        }
    }

    // MARK: - Model list

    private var modelList: some View {
        List(selection: $selection) {
            Section(Terms.flux3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(FluxModelVariant.flux3Klein.displayName).font(.callout)
                    Text("Distilled · \(FluxModelVariant.flux3Klein.defaultSteps) steps")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.model(.flux3Klein))
                VStack(alignment: .leading, spacing: 2) {
                    Text(FluxModelVariant.flux3KleinBase.displayName).font(.callout)
                    Text("Base · \(FluxModelVariant.flux3KleinBase.defaultSteps) steps")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.model(.flux3KleinBase))
            }
            Section("FLUX.2") {
                ForEach(FluxModelVariant.builtIn, id: \.self) { model in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.displayName).font(.callout)
                        Text(model.isDistilled
                            ? "Distilled · \(model.defaultSteps) steps"
                            : "Base · \(model.defaultSteps) steps")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .tag(Selection.model(model))
                }
            }
            Section("Ideogram") {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ideogram 4").font(.callout)
                    Text("Preset-based · BF16/Q8/Q4")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.model(.ideogram4))
            }
            Section("Krea") {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Krea 2 Turbo").font(.callout)
                    Text("Turbo · \(FluxModelVariant.krea2.defaultSteps) steps · BF16/Q8/Q4")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.model(.krea2))
            }
            Section("Qwen") {
                VStack(alignment: .leading, spacing: 2) {
                    Text(FluxModelVariant.qwen21Turbo.displayName).font(.callout)
                    Text("Turbo · \(FluxModelVariant.qwen21Turbo.defaultSteps) steps · Generate + Edit · BF16/Q8/Q4")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.model(.qwen21Turbo))
            }
            Section("Z-Image") {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Z-Image Turbo").font(.callout)
                    Text("Turbo · \(FluxModelVariant.zimageTurbo.defaultSteps) steps · BF16/Q8/Q4")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.model(.zimageTurbo))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Z-Image").font(.callout)
                    Text("Base · \(FluxModelVariant.zimage.defaultSteps) steps · BF16/Q8/Q4")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.model(.zimage))
            }
            Section("Upscale") {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SeedVR2").font(.callout)
                    Text("Image action · 3B/7B · BF16/Q8/Q4")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.seedVR2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Terms.kandinsky).font(.callout)
                    Text("Image action · 4B/Flash 2B · BF16/Q8/Q4")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Selection.kandinsky)
            }
        }
        .listStyle(.sidebar)
    }

    // MARK: - Per-model form

    private var modelForm: some View {
        let kind = FormKind(selection)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if kind == .seedVR2 || kind == .kandinsky {
                    manageDownloadsButton.padding([.horizontal, .top])
                } else {
                    modelHeader
                    Divider()
                }
                formBody(kind)
            }
        }
        .task(id: kind) {
            if kind.discoversServerFiles {
                await ensureComfyDiscovery()
            }
        }
    }

    private var modelHeader: some View {
        // The estimate is for the precision a new form starts at; the panel shows its own.
        let quantize = selectedModel.recommendedQuantize
        let typeLabel = selectedModel.isIdeogram4 ? "Preset-based" : (selectedModel.isStepDistilled ? "Distilled" : "Base model")
        let vramGB = selectedModel.approximateRAMGB(quantize: quantize, settings: settings)
        let quantLabel = quantize == 0 ? selectedModel.baseWeightLabel : "Q\(quantize)"
        let fit = RAMFit.of(ramGB: vramGB, physicalGB: RAMFit.physicalGB)

        return VStack(alignment: .leading, spacing: 6) {
            Text(selectedModel.displayName)
                .font(.headline)

            HStack(spacing: 10) {
                Label(
                    typeLabel,
                    systemImage: selectedModel.isStepDistilled ? "bolt.fill" : "cpu"
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                if vramGB > 0 {
                    EstimatePill(
                        text: "≈\(DisplayNumber.text(vramGB, fractionDigits: 0)) GB with \(quantLabel)",
                        systemImage: differentiateWithoutColor ? fit.systemImage : "memorychip",
                        role: fit.role
                    )
                    .help(fit.tooltip)
                    .accessibilityValue(fit.tooltip)
                }
            }

            manageDownloadsButton

            if selectedModel.isIdeogram4 {
                // Single string literal (no `+`) so the markdown links render and stay
                // clickable. The mflux-community Q8/Q4 repos are gated, each on its own
                // card; the BF16 one is not.
                Text("""
                Q8 and Q4 are gated — accept access on each repo, then set your \(Terms.huggingFace) token in \
                \(SettingsPath.text(.downloads)). \
                Q8: [mflux-community/ideogram-4-mflux-q8](https://huggingface.co/mflux-community/ideogram-4-mflux-q8). \
                Q4: [mflux-community/ideogram-4-mflux-q4](https://huggingface.co/mflux-community/ideogram-4-mflux-q4).
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
                .tint(.accentColor)
                .fixedSize(horizontal: false, vertical: true)
            }
            startingValuesNote
        }
        .padding()
    }

    /// Where a form's starting values went (HIG-W9-01): the panel keeps them, and a
    /// menu command puts them back.
    private var startingValuesNote: some View {
        Text(
            """
            Steps, guidance, precision and size are set in the parameters, which remember your \
            last values. Generate ▸ Reset Parameters to Model Defaults puts them back.
            """
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Opens the Models window on the selected row; downloads and removal live there.
    private var manageDownloadsButton: some View {
        Button("Manage Downloads…") {
            switch selection {
            case .seedVR2: router.show(.seedVR2, open: openWindow)
            case .kandinsky: router.show(.kandinsky, open: openWindow)
            case let .model(model): router.show(.model(model), open: openWindow)
            }
        }
    }

    @ViewBuilder
    private func formBody(_ kind: FormKind) -> some View {
        switch kind {
        case let .fluxComfy(model):
            fluxComfyFormContent(model: model, models: comfyModels)
        case let .flux(model):
            formContent(model: model)
        case .ideogram4:
            ideogram4FormContent()
        case .krea2:
            krea2FormContent(models: comfyModels)
        case let .zimage(model):
            zimageFormContent(model: model)
        case .qwen21:
            qwen21FormContent(models: comfyModels)
        case .seedVR2:
            seedVR2FormContent(models: comfyModels)
        case .kandinsky:
            kandinskyFormContent(models: comfyModels)
        }
    }

    /// Trigger ComfyUI model discovery when a remote-capable form (Krea 2, an upscaler) appears, but only if some family is in
    /// remote mode with a URL set and lists haven't already loaded for that exact server. This is what populates the pickers
    /// on first open (the `.onChange` handlers alone never fire unless a value actually changes).
    private func ensureComfyDiscovery() async {
        guard settings.comfyBackendEnabled.values.contains(true) else { return }
        let trimmed = settings.comfyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !comfyModels.hasLoaded(for: trimmed) {
            comfyModels.refresh(baseURL: trimmed)
        }
    }
}
