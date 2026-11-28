import SwiftUI

/// Z-Image submission form. Text-to-image (+ optional img2img init image):
/// prompt, dimensions, steps, seed/batch, LoRA, and output folder. The distilled
/// Turbo variant is guidance-free (no guidance slider, no negative prompt); the
/// base variant adds classifier-free guidance and a negative prompt.
struct ZImageParamsPanelView: View {
    @Bindable var params: ZImageParamsPanelState
    /// Forwarded from ContentView — turns scenario-generated prompts into one job each.
    var onQueueScenarioBatch: ([String]) -> Void = { _ in }
    @Environment(AppSettings.self) private var settings
    @Environment(TimingStore.self) private var timing
    @Environment(LoraLibraryStore.self) private var loraLibrary

    @StateObject private var clipboardMonitor =
        ClipboardImageMonitor(imageExtensions: ["png", "jpg", "jpeg", "webp"])

    /// Learned-time estimate for the current Z-Image configuration.
    private var estimate: TimingStore.Estimate? {
        timing.estimate(
            model: params.variant.rawValue,
            quantize: params.quantize, lowRam: false,
            steps: params.steps,
            megapixels: Double(params.width * params.height) / 1_000_000
        )
    }

    var body: some View {
        PromptSection(
            prompt: $params.prompt,
            negativePrompt: $params.negativePrompt,
            info: params.isTurbo
                ? "Describe what you want to generate. Z-Image Turbo is distilled and runs "
                + "guidance-free for fast, single-pass generation."
                : "Describe what you want to generate. Base Z-Image uses classifier-free "
                + "guidance; add a negative prompt to steer away from elements.",
            tokenSoftCap: params.variant.promptTokenSoftCap,
            showsNegativePrompt: !params.isTurbo,
            negativePromptHint: "Describe elements to avoid",
            onQueueScenarioBatch: onQueueScenarioBatch
        )

        Divider()

        SectionContainerView(
            title: "Image Input",
            info: "Optional reference image for image-to-image generation. Drag an image "
                + "here or click to browse. Higher strength = closer to the original image. "
                + "Lower strength = more creative, prompt dominates."
        ) {
            Img2ImgInputView(
                imagePath: $params.imagePath, imageStrength: $params.imageStrength,
                clipboardHasImage: clipboardMonitor.hasImage, pastePrefix: "pasted-zimage"
            ) { params.adoptImg2ImgSource($0, settings: settings) }
        }
        .onAppear { clipboardMonitor.start() }
        .onDisappear { clipboardMonitor.stop() }

        Divider()

        FolderSection(board: $params.board)

        Divider()

        SectionContainerView(title: nil, info: nil) {
            VStack(alignment: .leading, spacing: 6) {
                DimensionPickerView(
                    width: $params.width, height: $params.height, constraints: .zimage, estimate: estimate
                )
                PidDecodeToggleView(
                    pidDecode: $params.pidDecode, pidDegradeSigma: $params.pidDegradeSigma,
                    width: params.width, height: params.height, family: .zimage
                )
            }
        }

        Divider()

        SectionContainerView(title: nil, info: nil) {
            StepsSeedRow(
                steps: $params.steps, seed: $params.seed, model: params.variant,
                stepsInfo: params.isTurbo
                    ? "Z-Image Turbo is distilled for ~8 steps. More steps add compute "
                    + "with diminishing returns; fewer may reduce quality."
                    : "Base Z-Image needs more steps than the Turbo variant — 30–50 is "
                    + "typical. More steps = more compute with diminishing quality returns."
            )
        }

        if !params.isTurbo {
            Divider()
            SectionContainerView(
                title: "Guidance",
                info: "How closely the model follows your prompt. Higher = stricter adherence "
                    + "but can over-saturate. 3–5 is typical. Z-Image Turbo runs guidance-free."
            ) {
                GuidanceSlider(guidance: $params.guidance, hint: "Higher = follows prompt more strictly.")
            }
        }

        Divider()

        LoraManagerView(
            loras: $params.loras,
            showAdd: false,
            defaultLoras: loraLibrary.defaultLoras(for: .zimage),
            modelFamily: .zimage,
            library: loraLibrary,
            onInsertTriggerWords: { params.prompt = insertTriggerWords($0, into: params.prompt) },
            onReset: {
                params.loras = loraLibrary.defaultLoras(for: .zimage)
            }
        )
        .padding(.bottom, 8)
    }
}
