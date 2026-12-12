import AppKit
import SwiftUI

private struct OverlayScrollerApplicator: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ nsView: NSView, context _: Context) {
        DispatchQueue.main.async {
            nsView.enclosingScrollView?.scrollerStyle = .overlay
        }
    }
}

struct ParamsPanelView: View {
    /// Every family's form. Flux's is drawn here; each other family's goes to its own panel.
    let forms: FamilyForms
    /// Flux's form, bound for the controls drawn here.
    @Bindable private var params: ParamsPanelState
    @Environment(AppSettings.self) private var settings
    @Environment(\.undoManager) private var undoManager
    @Environment(TimingStore.self) private var timing
    @Environment(LoraLibraryStore.self) private var loraLibrary

    @State private var showingTemplatePicker: Bool = false
    /// Waits for the template popover to close, then becomes `templateEdit`.
    @State private var pendingTemplateEdit: TemplateEditRequest?
    @State private var templateEdit: TemplateEditRequest?
    @StateObject private var clipboardMonitor =
        ClipboardImageMonitor(imageExtensions: ["png", "jpg", "jpeg", "webp"])

    /// Learned-time estimate for the current Flux configuration. Keyed by
    /// model/quantize/low-RAM; the per-step term is fitted against megapixels.
    private var fluxEstimate: TimingStore.Estimate? {
        timing.estimate(
            model: TimingStore.fluxModelKey(params.model, customRepo: params.customModelRepo),
            quantize: params.quantize, lowRam: params.lowRam,
            steps: params.steps,
            megapixels: Double(params.width * params.height) / 1_000_000
        )
    }

    var body: some View {
        // The model selector lives in the toolbar (ContentView.mainToolbar);
        // this panel covers the family-specific params only.
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch params.modelFamily {
                case .flux:
                    fluxContent
                case .ideogram4:
                    Ideogram4ParamsPanelView(params: forms.ideogram4)
                case .krea2:
                    Krea2ParamsPanelView(
                        params: forms.krea2,
                        clipboardHasImage: clipboardMonitor.hasImage
                    )
                case .zimage:
                    ZImageParamsPanelView(
                        params: forms.zimage,
                        clipboardHasImage: clipboardMonitor.hasImage
                    )
                case .qwen21:
                    Qwen21ParamsPanelView(
                        params: forms.qwen21,
                        clipboardHasImage: clipboardMonitor.hasImage
                    )
                case .seedvr2:
                    EmptyView() // upscaler has no params panel — driven by the Upscale sheet
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(OverlayScrollerApplicator())
        }
        .scrollIndicators(.automatic)
        .contentMargins(.trailing, 5, for: .scrollContent)
        .onAppear { clipboardMonitor.start() }
        .onDisappear { clipboardMonitor.stop() }
    }

    // MARK: - Flux content

    @ViewBuilder
    private var fluxContent: some View {
        // Generation mode (Generate vs Edit) — not shown for custom repos.
        if params.model != .custom {
            modePickerRow
            Divider()
        }

        // Style
        SectionContainerView(
            title: "Style",
            info: "Stacks preset style additions on your prompt — lighting, camera," +
                " detail level, shot type. Select multiple. Applied at generation time;" +
                " your prompt text stays clean."
        ) {
            styleRow
        }

        Divider()

        // Prompt
        SectionContainerView(
            title: "Prompt",
            info: "Describe what you want to generate. Be specific about subjects, " +
                "lighting, style, and mood. More detail generally produces better results.\n\n" +
                PromptSection.wildcardHelp
        ) {
            promptEditor
            if params.sendsNegativePrompt {
                negativePromptEditor
            }
            // mflux has no FLUX 3 upsampler: only ComfyUI's template has one.
            if params.loadsAs.isFlux3, settings.runsOnComfy(params.loadsAs) {
                upsampleToggle
            }
        } accessory: {
            PromptAccessoryButtons(prompt: $params.prompt)
        }

        if params.showsLayout, !params.isEditMode {
            Flux3LayoutSection(params: params)
        }

        // Image input
        if params.isEditMode {
            SectionContainerView(
                title: "Image Input",
                info: "One or more reference images for editing. Order matters: list the " +
                    "primary subject first. Prompt describes the edit — " +
                    "e.g. \"make her wear the glasses\"."
            ) {
                EditImageListView(paths: $params.editImagePaths, clipboardHasImage: clipboardMonitor.hasImage)
            }
            if params.showsLayout {
                Flux3LayoutSection(params: params)
            }
        } else if params.loadsAs.isFlux3 {
            SectionContainerView(
                title: "Image Input",
                info: "FLUX 3 Image Klein has no image-to-image mode — reference images are only used in Edit mode."
            ) {
                // A custom checkpoint's form has no Generate/Edit switch.
                Text(params.model == .custom
                    ? "No img2img for FLUX 3."
                    : "No img2img for FLUX 3. Switch to Edit above to use reference images.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Img2ImgInputView(
                imagePath: $params.imagePath, imageStrength: $params.imageStrength,
                clipboardHasImage: clipboardMonitor.hasImage, pastePrefix: "pasted-image"
            ) { params.adoptImg2ImgSource($0, settings: settings) }
        }

        Divider()

        FolderSection(board: $params.board)

        Divider()

        SectionContainerView(title: nil, info: nil) {
            VStack(alignment: .leading, spacing: 6) {
                if params.showsSizePicker {
                    DimensionPickerView(
                        width: $params.width,
                        height: $params.height,
                        constraints: params.model.dimensionConstraints,
                        estimate: fluxEstimate
                    )
                } else {
                    Text("FLUX 3 edits take the first reference image's size.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // Neither FLUX 3 CLI implements PiD decode.
                if !params.loadsAs.isFlux3 {
                    PidDecodeToggleView(
                        pidDecode: $params.pidDecode, pidDegradeSigma: $params.pidDegradeSigma,
                        width: params.width, height: params.height, family: .flux
                    )
                }
            }
        }

        Divider()

        SectionContainerView(title: nil, info: nil) {
            StepsSeedRow(
                steps: $params.steps, seed: $params.seed, model: params.model,
                stepsInfo: "Number of denoising iterations. Distilled models (Klein 4B/9B) work"
                    + " well at 4 steps. Base models need 30–50. More steps = more compute"
                    + " time with diminishing quality returns.",
                seedInfo: "Controls the randomness of generation. The same seed + prompt"
                    + " produces the same image every time — great for iteration."
                    + " Use -1 for a unique result each run."
            )
        }

        if params.takesGuidance {
            Divider()
            SectionContainerView(
                title: "Guidance",
                info: "How closely the model follows your prompt. Higher = stricter adherence but " +
                    "can over-saturate. 3–7 is typical for base models. Distilled Klein models always use 1.0."
            ) {
                GuidanceSlider(guidance: $params.guidance, hint: "Higher = follows prompt more strictly")
            }
        }

        Divider()

        LoraManagerView(
            loras: $params.loras,
            showAdd: false,
            defaultLoras: loraLibrary.defaultLoras(for: .flux),
            library: loraLibrary,
            onInsertTriggerWords: { params.prompt = insertTriggerWords($0, into: params.prompt) },
            onReset: {
                params.loras = loraLibrary.defaultLoras(for: .flux)
            }
        )
        .padding(.bottom, 8)
    }

    // MARK: - Style (template) row

    private var styleRow: some View {
        HStack(alignment: .center, spacing: 6) {
            // StyleChips is a single stable view at this position so the popover
            // anchor survives the empty → active transition without dismissing.
            StyleChips(showingPicker: $showingTemplatePicker)
                .popover(isPresented: $showingTemplatePicker) { templatePickerPopover }
                .restoresFocus(afterPopover: showingTemplatePicker)
                // Generate ▸ Style Templates… (HIG-W2-05).
                .focusedSceneValue(\.promptTemplates, MenuBarAction { showingTemplatePicker = true })
        }
        // The edit sheet is asked for as the popover closes, never from inside
        // it (HIG-W4-04). Save replaces the template it edits, or adds a new one.
        .onChange(of: showingTemplatePicker) { _, showing in
            guard !showing, let request = pendingTemplateEdit else { return }
            pendingTemplateEdit = nil
            templateEdit = request
        }
        .sheet(item: $templateEdit) { request in
            TemplateEditSheet(template: request.template, libraryPath: settings.outputDir) { saved in
                if let index = settings.customTemplates.firstIndex(where: { $0.id == saved.id }) {
                    settings.customTemplates[index] = saved
                } else {
                    settings.customTemplates.append(saved)
                }
            }
        }
    }

    private var templatePickerPopover: some View {
        PromptTemplatePickerView(undoManager: undoManager) { template in
            pendingTemplateEdit = TemplateEditRequest(template: template)
            showingTemplatePicker = false
        }
        .environment(settings)
    }

    // MARK: - Prompt editor (auto-expanding)
    //
    // An invisible Text drives the height: it grows with content (fixedSize vertical),
    // and the TextEditor overlays it exactly. .background() would be constrained to the
    // TextEditor's existing height — useless. The overlay approach is the correct pattern.
    //
    // When style templates are active, ghost text (template additions) is appended in
    // tertiaryLabelColor and is non-editable. The height driver includes the ghost text
    // so the field expands to show the full combined content.

    private var promptEditor: some View {
        promptField(
            text: $params.prompt,
            placeholder: "Describe your image…",
            label: "Prompt",
            hint: "Describe the image you want to generate",
            ghostSuffix: resolvedPositiveGhost,
            tokenSoftCap: params.model.promptTokenSoftCap
        )
    }

    private var negativePromptEditor: some View {
        promptField(
            text: $params.negativePrompt,
            placeholder: "Negative prompt (optional)…",
            label: "Negative prompt",
            hint: "Describe elements to avoid or suppress in the generated image",
            ghostSuffix: resolvedNegativeGhost
        )
    }

    /// FLUX 3 on ComfyUI only. Layout boxes show it off and disabled: the upsampler would strip their tags.
    /// The saved setting is kept, so removing the boxes brings it back.
    private var upsampleToggle: some View {
        let ready = FluxRunnerSpec.flux3UpsamplerReady(settings: settings)
        let blocked = params.layoutBlocksUpsample
        return Toggle("Upsample prompt", isOn: Binding(
            get: { params.upsamplePrompt && !params.layoutBlocksUpsample },
            set: { params.upsamplePrompt = $0 }
        ))
        .font(.caption)
        .disabled(blocked || !params.canToggleUpsample(upsamplerReady: ready))
        .help(
            blocked
                ? "Layout boxes are on: the upsampler would remove their tags. Remove the boxes to upsample."
                : ready
                ? "The server's FLUX 3 prompt upsampler expands the prompt into a detailed caption before encoding. "
                + "Slower."
                : "Set the prompt upsampler's CLIP file under FLUX.3 Klein in Settings ▸ Models first."
        )
    }

    /// Chains active templates on the positive prompt and returns the suffix they add.
    /// Returns "" when templates are inactive or when the result can't be represented
    /// as a simple suffix (e.g. templates that reorder text around {prompt}).
    private var resolvedPositiveGhost: String {
        guard !settings.activeTemplates.isEmpty else { return "" }
        var resolved = params.prompt
        for template in settings.activeTemplates {
            resolved = template.apply(to: resolved, negativePrompt: "", supportsNegativePrompt: false).positive
        }
        guard resolved.hasPrefix(params.prompt) else { return "" }
        return String(resolved.dropFirst(params.prompt.count))
    }

    private var resolvedNegativeGhost: String {
        guard !settings.activeTemplates.isEmpty, params.sendsNegativePrompt else { return "" }
        var resolved = params.negativePrompt
        for template in settings.activeTemplates {
            resolved = template.apply(to: "", negativePrompt: resolved, supportsNegativePrompt: true).negative
        }
        guard resolved.hasPrefix(params.negativePrompt) else { return "" }
        return String(resolved.dropFirst(params.negativePrompt.count))
    }

    // MARK: - Mode picker (Generate vs Edit, Flux.2 only)

    private var modePickerRow: some View {
        let info = "Generate: create or modify images from text + optional reference"
            + " (img2img).\n\nEdit: compose multiple images with instructions — e.g. two"
            + " images plus \"make her wear the glasses\". Works with a single image too."
        return SectionContainerView(title: "Generation Mode", info: info) {
            Picker("Generation Mode", selection: $params.isEditMode) {
                Text("Generate").tag(false)
                Text("Edit").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity)
            .onChange(of: params.isEditMode) { _, editing in
                if editing {
                    params.imagePath = ""
                } else {
                    params.editImagePaths = []
                }
            }
        }
    }

    init(forms: FamilyForms) {
        self.forms = forms
        params = forms.flux
    }

    private func promptField(
        text: Binding<String>,
        placeholder: String,
        label: String,
        hint: String,
        ghostSuffix: String = "",
        tokenSoftCap: Int? = nil
    ) -> some View {
        GrowingPromptField(
            text: text,
            placeholder: placeholder,
            label: label,
            hint: hint,
            ghostSuffix: ghostSuffix,
            tokenSoftCap: tokenSoftCap
        )
    }

    private func sectionHeader(_ title: String, info: String?) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
            if let info {
                InfoButton(title: title, description: info)
            }
        }
    }
}

extension View {
    /// Highlights a drop target with an accent-colored rounded overlay while `active`.
    /// Shared by the img2img input and the edit reference list.
    func dropHighlight(_ active: Bool) -> some View {
        overlay {
            if active {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.accentColor.opacity(0.45))
                    .padding(-10)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Makes a small reference thumbnail a button that shows the image at
    /// `imagePath` larger, in a popover. Shared by the img2img reference
    /// thumbnail and the edit-image list rows.
    func thumbnailPreview(imagePath: String) -> some View {
        modifier(ThumbnailPreview(imagePath: imagePath))
    }
}

/// A reference thumbnail's larger preview. It opens on a click (or Space), not
/// on hover: a popover appears when asked for, and never covers the panel as
/// the pointer passes (HIG-W4-21). The image is read off the main thread.
struct ThumbnailPreview: ViewModifier {
    /// `size` scaled to fit within `limit` points on its longer side, keeping
    /// its aspect ratio. A smaller image keeps its own size.
    nonisolated static func fittedSize(_ size: CGSize, limit: CGFloat = 360) -> CGSize {
        let longer = max(size.width, size.height)
        guard longer > 0 else { return .zero }
        let scale = min(1, limit / longer)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    let imagePath: String

    @State private var isShowing = false
    @State private var image: NSImage?
    /// The path `image` was read from: the popover opens only once it matches.
    @State private var loadedPath: String?
    /// A click that came before the read finished: the popover opens when it does.
    @State private var showWhenLoaded = false

    func body(content: Content) -> some View {
        Button {
            if loadedPath == imagePath {
                isShowing.toggle()
            } else {
                showWhenLoaded = true
            }
        } label: { content }
            .buttonStyle(.plain)
            .help("Click to see the image larger")
            .accessibilityLabel("Preview \(URL(fileURLWithPath: imagePath).lastPathComponent)")
            .accessibilityHint("Shows the image larger")
            // Read as soon as the thumbnail shows, not when the popover opens: a
            // macOS popover keeps the size it opened at, so it must open around
            // the finished image, never around a placeholder.
            .task(id: imagePath) {
                let path = imagePath
                let read = await Task.detached(priority: .userInitiated) { NSImage(contentsOfFile: path) }.value
                guard !Task.isCancelled else { return }
                image = read
                loadedPath = path
                if showWhenLoaded {
                    showWhenLoaded = false
                    isShowing = true
                }
            }
            .popover(isPresented: $isShowing, arrowEdge: .trailing) {
                Group {
                    if let image, image.size.width > 0 {
                        let size = Self.fittedSize(image.size)
                        Image(nsImage: image)
                            .resizable()
                            .frame(width: size.width, height: size.height)
                            .accessibilityHidden(true)
                    } else {
                        Text("The image can't be opened.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(8)
            }
    }
}
