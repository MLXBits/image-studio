import SwiftUI

/// The toolbar's model pill: which model and precision the next job uses and whether it
/// is warm. Built like the residency pills: the label opens the Models window, the eject
/// button beside it unloads the warm model, and the chevron last switches between models.
struct ModelButton: View {
    static let minWidth: CGFloat = 200
    static let maxWidth: CGFloat = 320

    let model: FluxModelVariant
    let customRepo: String
    let customBase: FluxModelVariant
    let quantize: Int
    /// The selected family runs on ComfyUI, where the local warm driver plays no part.
    let routesToComfy: Bool
    /// A job is running: the chevron's rows are disabled, as **Use** is.
    let busy: Bool
    let onOpen: () -> Void
    let onUse: (ModelManagerRouter.UseRequest) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(MfluxDriverController.self) private var driver
    @Environment(WeightDownloadStore.self) private var weightDownloads
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private var isCustom: Bool {
        model == .custom
    }

    private var selection: ModelSelection {
        .picked(model, quantize: quantize, customRepo: customRepo, customBase: customBase)
    }

    private var halo: WarmHalo {
        WarmHalo.of(
            selection: routesToComfy ? nil : selection.key,
            loaded: driver.loadedSelectionKey,
            loading: driver.loadingSelectionKey
        )
    }

    private var quantLabel: String {
        quantize == 0 ? model.baseWeightLabel : "Q\(quantize)"
    }

    private var caption: [ModelButtonCaption.Segment] {
        let ramGB = model.approximateRAMGB(quantize: quantize, settings: settings)
        let onDisk = model.isOnDisk(quantize: quantize, savedIn: settings.effectiveMfluxCacheDir, hubDir: settings.hfHubDir)
        return ModelButtonCaption.segments(for: .init(
            runsOnComfy: routesToComfy,
            quantLabel: quantLabel,
            overrideRepo: settings.modelSourceOverride(for: model),
            customLoadsAs: isCustom ? customBase.displayName : nil,
            ramGB: ramGB,
            fit: RAMFit.of(ramGB: ramGB, physicalGB: RAMFit.physicalGB),
            downloadGB: onDisk ? nil : model.approximateSizeGB(quantize: quantize),
            warmGB: halo == .warm ? driver.loadedMemoryGB : nil
        ))
    }

    var body: some View {
        // Reading the revision re-checks the cached flags when a download or removal finishes.
        let _ = weightDownloads.revision // swiftlint:disable:this redundant_discardable_let
        // Built like the toolbar's residency pills: an icon and a label, then icon buttons.
        // The toolbar item's glass draws the capsule.
        HStack(spacing: 4) {
            Button(action: onOpen) {
                HStack(spacing: 6) {
                    ModelStateIcon(halo: halo, routesToComfy: routesToComfy, reduceMotion: reduceMotion)
                    // Grows with the name between the two widths; past the maximum, the name truncates.
                    CappedWidth(maxWidth: Self.maxWidth - 2 * IconButtonMetrics.compact - 24) {
                        mainLabel
                            .frame(minWidth: Self.minWidth - 2 * IconButtonMetrics.compact - 24, alignment: .leading)
                    }
                }
            }
            .buttonStyle(PillLabelButtonStyle())
            .accessibilityLabel(accessibilityText)
            .accessibilityHint("Opens the Models window")

            if driver.isLoaded {
                PillEjectButton { driver.eject() }
                    .disabled(driver.isGenerating)
                    .iconLabel("Unload Warm Model")
            }

            // Rightmost, as a pop-up's arrow is.
            Menu {
                switchMenu
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
            }
            // A button-styled menu takes the icon button's hover and pressed states.
            .menuStyle(.button)
            .buttonStyle(.iconButtonCompact)
            .menuIndicator(.hidden)
            .fixedSize()
            .iconLabel("Switch Model")
        }
        // No leading padding: the label's hover fill reaches the capsule's round end.
        .padding(.trailing, 4)
        // A toolbar item shows one tooltip, the first `.help` in it, so the pill gives it.
        .help(driver.isLoaded
            ? (driver.isGenerating
                ? "The model the next job uses. Click for the Models window, or switch it with the chevron. Generating, so it can't unload."
                : "The model the next job uses. Click for the Models window, switch it with the chevron, or unload the warm model.")
            : "The model the next job uses. Click for the Models window, or switch it with the chevron.")
    }

    private var mainLabel: some View {
        VStack(alignment: .leading, spacing: 1) {
            title
            captionLine
        }
    }

    @ViewBuilder private var title: some View {
        if isCustom {
            HStack(spacing: 0) {
                Text("Custom · ").fixedSize()
                Text(customRepo.isEmpty ? "no repo" : ModelSelection.shortName(of: customRepo))
                    .truncationMode(.middle)
            }
            .lineLimit(1)
        } else {
            Text(model.displayName).lineLimit(1)
        }
    }

    private var captionLine: some View {
        let segments = caption
        return HStack(spacing: 4) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if index > 0 {
                    Text("·")
                }
                // The fit's hue goes on its glyph; the text stays secondary (HIG-W8-23).
                HStack(spacing: 2) {
                    if let image = symbol(for: segment) {
                        Image(systemName: image).foregroundStyle(color(for: segment.tone))
                    }
                    Text(segment.text).truncationMode(.middle)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var accessibilityText: String {
        let repo = ModelSelection.shortName(of: customRepo)
        let name = isCustom ? "Custom, \(repo.isEmpty ? "no repo" : repo)" : model.displayName
        let state = switch halo {
        case .warm: String(localized: "loaded", comment: "Model state, spoken by VoiceOver")
        case .loading: String(localized: "loading", comment: "Model state, spoken by VoiceOver")
        case .cold: String(localized: "not loaded", comment: "Model state, spoken by VoiceOver")
        }
        // A fit segment says its fit too: on screen only its colour does.
        let details = caption.map { segment in
            if case let .fit(fit) = segment.tone {
                return "\(segment.text), \(fit.tooltip)"
            }
            return segment.text
        }.joined(separator: ", ")
        // A ComfyUI run never loads locally, so the local state would only mislead.
        return routesToComfy ? "Model, \(name), \(details)" : "Model, \(name), \(details), \(state)"
    }

    // MARK: - Chevron menu

    /// The chevron's menu. Generate ▸ Model shows the same content, published by the main window.
    private var switchMenu: ModelSwitchMenuContent {
        ModelSwitchMenuContent(
            settings: settings, model: model, customRepo: customRepo, customBase: customBase, quantize: quantize,
            busy: busy, onOpen: onOpen, onUse: onUse
        )
    }

    /// A fit segment's own symbol in place of its icon, when colour can't carry it.
    private func symbol(for segment: ModelButtonCaption.Segment) -> String? {
        if differentiateWithoutColor, case let .fit(fit) = segment.tone {
            return fit.systemImage
        }
        return segment.systemImage
    }

    private func color(for tone: ModelButtonCaption.Tone) -> Color {
        switch tone {
        case .secondary: .secondary
        case let .fit(fit): fit.color
        }
    }
}

/// The downloaded models to switch to, with a check on the current one, then
/// Custom and the Models window: the model button's chevron menu and
/// Generate ▸ Model. Its inputs are explicit, so the menu bar can show it.
struct ModelSwitchMenuContent: View {
    let settings: AppSettings
    let model: FluxModelVariant
    let customRepo: String
    let customBase: FluxModelVariant
    let quantize: Int
    /// A job is running: every row but Custom without a repo is disabled.
    let busy: Bool
    let onOpen: () -> Void
    let onUse: (ModelManagerRouter.UseRequest) -> Void

    private var isCustom: Bool {
        model == .custom
    }

    var body: some View {
        let groups = ModelSwitchMenu.groups(
            sections: ModelInventory.sections,
            rows: Dictionary(uniqueKeysWithValues: ModelInventory.sections.flatMap(\.models).map {
                ($0, settings.inventoryRow(for: $0))
            }),
            current: isCustom ? nil : .picked(model, quantize: quantize, customRepo: customRepo, customBase: customBase),
            overridden: Set(FluxModelVariant.allModels.filter { settings.modelSourceOverride(for: $0) != nil })
        )
        if groups.isEmpty && customRepo.isEmpty {
            Text("No models downloaded")
        }
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
            if index > 0 {
                Divider()
            }
            ForEach(group) { entry in
                Toggle(isOn: Binding(get: { entry.isCurrent }, set: { _ in pick(entry) })) {
                    Text(entry.unavailableNote.map { "\(entry.title) — \($0)" } ?? entry.title)
                }
                .disabled(busy || entry.unavailableNote != nil)
            }
        }
        // A set repo, or the current selection: Custom without a repo, whose row opens its pane.
        let repoName = ModelSelection.shortName(of: customRepo)
        if isCustom || !repoName.isEmpty {
            Divider()
            Toggle(isOn: Binding(get: { isCustom }, set: { _ in repoName.isEmpty ? onOpen() : pickCustom() })) {
                Text("Custom · \(repoName.isEmpty ? "no repo" : repoName)")
            }
            .disabled(busy && !repoName.isEmpty)
        }
        Divider()
        // Opens a window, so no ellipsis (HIG-W2-11).
        Button("Open Models Window", action: onOpen)
    }

    private func pick(_ entry: ModelSwitchMenu.Entry) {
        // An overridden model keeps the current precision: its repo fixes its own.
        onUse(.init(model: entry.model, quantize: entry.quantize ?? quantize))
    }

    private func pickCustom() {
        onUse(.init(custom: .init(repo: customRepo, loadsAs: customBase)))
    }
}

/// Proposes at most `maxWidth` to its one subview and takes the subview's size: a cap that,
/// unlike `.frame(maxWidth:)`, never stretches the content to the cap.
private struct CappedWidth: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        return subview.sizeThatFits(capped(proposal))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: capped(ProposedViewSize(width: bounds.width, height: bounds.height)))
    }

    private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: min(proposal.width ?? maxWidth, maxWidth), height: proposal.height)
    }
}

/// The pill's leading icon, the warm state: a memory chip in outline while the model isn't
/// loaded, pulsing while it loads, filled in the accent once it's in memory. Fill and outline
/// carry it without colour. A ComfyUI run has no local state: the ComfyUI pill's server.
private struct ModelStateIcon: View {
    let halo: WarmHalo
    let routesToComfy: Bool
    let reduceMotion: Bool

    private var symbol: String {
        if routesToComfy {
            return "server.rack"
        }
        return halo == .cold ? "memorychip" : "memorychip.fill"
    }

    private var isLit: Bool {
        !routesToComfy && halo != .cold
    }

    /// The opacities to cycle through: two while pulsing, one when steady. One shape for
    /// every state, so a change of state never rebuilds the view.
    private var strengths: [Double] {
        switch routesToComfy ? .cold : halo {
        case .cold, .warm: [1]
        case .loading: reduceMotion ? [0.6] : [0.3, 1]
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.callout)
            .foregroundStyle(isLit ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .phaseAnimator(strengths) { view, strength in
                view.opacity(strength)
            } animation: { _ in
                .easeInOut(duration: 0.9)
            }
            .accessibilityHidden(true)
    }
}

/// The model pill's label: the residency pills' content, made a button. Hover and press
/// show its target, as the icon buttons beside it do.
private struct PillLabelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PillLabelBody(configuration: configuration)
    }
}

private struct PillLabelBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .padding(.vertical, 2)
            .background {
                // The leading end follows the capsule's round end (SwiftUI caps the 100pt radius at
                // half the height); the trailing corners match the icon buttons beside it.
                UnevenRoundedRectangle(
                    topLeadingRadius: 100,
                    bottomLeadingRadius: 100,
                    bottomTrailingRadius: IconButtonMetrics.cornerRadius,
                    topTrailingRadius: IconButtonMetrics.cornerRadius
                )
                .fill(Color.primary.opacity(hovering && isEnabled ? 0.08 : 0))
            }
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.1), value: hovering)
    }
}
