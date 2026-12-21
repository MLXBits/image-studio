import SwiftUI

/// Krea 2 Turbo submission form. Turbo text-to-image (+ optional img2img init
/// image): prompt (+ optional negative prompt when CFG is on), dimensions, steps,
/// guidance, seed/batch, LoRA, and output folder. Sampler is fixed (er_sde) and
/// there is no multi-image edit path.
struct Krea2ParamsPanelView: View {
    @Bindable var params: Krea2ParamsPanelState
    /// Whether the clipboard holds an image, from the hosting panel's monitor.
    var clipboardHasImage = false
    @Environment(AppSettings.self) private var settings
    @Environment(TimingStore.self) private var timing
    @Environment(LoraLibraryStore.self) private var loraLibrary

    private var onComfy: Bool {
        settings.runsOnComfy(.krea2)
    }

    /// Learned-time estimate for the current Krea 2 configuration. Low-RAM is a
    /// Settings value, so it is read live rather than from the panel state.
    private var estimate: TimingStore.Estimate? {
        timing.estimate(
            model: "krea2",
            quantize: params.quantize, lowRam: settings.resolvedDefaults(for: .krea2).lowRam,
            steps: params.steps,
            megapixels: Double(params.width * params.height) / 1_000_000
        )
    }

    var body: some View {
        StyleSection()

        Divider()

        PromptSection(
            prompt: $params.prompt,
            negativePrompt: $params.negativePrompt,
            info: onComfy
                ? "Describe what you want to generate. Krea 2 Turbo runs at CFG 1.0 by default; "
                + "raise Guidance above 1 for stricter adherence. ComfyUI's graph has no negative prompt."
                : "Describe what you want to generate. Krea 2 Turbo runs at CFG 1.0 by default; "
                + "raise Guidance above 1 to enable the negative prompt and stricter adherence.",
            tokenSoftCap: FluxModelVariant.krea2.promptTokenSoftCap,
            showsNegativePrompt: params.offersNegativePrompt(settings: settings),
            sendsNegativePrompt: params.offersNegativePrompt(settings: settings),
            negativePromptHint: "Describe elements to avoid (only used when Guidance > 1)"
        )

        Divider()

        Img2ImgInputView(
            imagePath: $params.imagePath, imageStrength: $params.imageStrength,
            clipboardHasImage: clipboardHasImage, pastePrefix: "pasted-krea2"
        ) { params.adoptImg2ImgSource($0, settings: settings) }

        Divider()

        FolderSection(board: $params.board)

        Divider()

        SectionContainerView(title: nil, info: nil) {
            VStack(alignment: .leading, spacing: 6) {
                DimensionPickerView(
                    width: $params.width, height: $params.height, constraints: .krea2, estimate: estimate
                )
                PidDecodeToggleView(
                    pidDecode: $params.pidDecode, pidDegradeSigma: $params.pidDegradeSigma,
                    width: params.width, height: params.height, family: .krea2
                )
            }
        }

        Divider()

        SectionContainerView(title: nil, info: nil) {
            StepsSeedRow(
                steps: $params.steps, seed: $params.seed, model: .krea2,
                stepsInfo: "Krea 2 Turbo is distilled for 8 steps. More steps add compute "
                    + "with diminishing returns; fewer may reduce quality."
            )
        }

        Divider()

        SectionContainerView(
            title: "Guidance",
            info: "How closely the model follows your prompt. Krea 2 Turbo is tuned for CFG 1.0; "
                + "values above 1 enable classifier-free guidance "
                + (onComfy ? "" : "(and the negative prompt) ")
                + "at the cost of a second forward pass per step."
        ) {
            GuidanceSlider(guidance: $params.guidance, hint: "Higher = follows prompt more strictly. 1.0 = turbo default.")
        }

        Divider()

        LoraManagerView(
            loras: $params.loras,
            showAdd: false,
            defaultLoras: loraLibrary.defaultLoras(for: .krea2),
            modelFamily: .krea2,
            library: loraLibrary,
            onInsertTriggerWords: { params.prompt = insertTriggerWords($0, into: params.prompt) },
            onReset: {
                params.loras = loraLibrary.defaultLoras(for: .krea2)
            }
        )
        .padding(.bottom, 8)
    }
}
