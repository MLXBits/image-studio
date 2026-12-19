import AppKit
import SwiftUI

/// Identifies the two images in the Compare overlay by gallery id.
struct ComparePair: Equatable {
    var selectId: UUID
    var candidateId: UUID
}

/// Lightroom-style two-up Compare overlay: a pinned **Select** (your current champion)
/// on the left and a **Candidate** challenger on the right. Zoom and pan are *linked*
/// across both panes so you inspect the same region at the same magnification. Arrow
/// keys cycle the candidate through its siblings while the select holds still; ↑/⏎
/// promotes the candidate to select (swap). Culling keys (p/x/u, 0–5) act on the
/// candidate — the image under evaluation.
struct CompareView: View {
    private static let imagePadding: CGFloat = 16

    let selectItem: GalleryItem
    let candidateItem: GalleryItem
    /// What VoiceOver says for each image. Worked out by the caller: the panes
    /// redraw on every zoom and pan step, and reading a sidecar can touch the file.
    let descriptions: (select: String, candidate: String)
    /// 1-based position of the candidate among its siblings, and the sibling count,
    /// for the "3 / 12" readout. `count <= 1` hides the cycle affordance; a nil
    /// position (a candidate from another folder) hides the readout only.
    var candidatePosition: Int? = 1
    var candidateCount: Int = 1
    let onDismiss: () -> Void
    let onCycleCandidate: (Int) -> Void
    let onSwap: () -> Void
    let onFlagCandidate: (PickFlag?) -> Void
    let onRateCandidate: (Int) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var selectImage: NSImage?
    @State private var candidateImage: NSImage?
    @State private var zoom = ImageZoomState()
    @State private var selectFrame: CGRect = .zero
    @State private var viewFrame: CGRect = .zero
    @State private var monitors = EventMonitors()
    @State private var hostWindow = WindowRef()

    private var canCycle: Bool {
        candidateCount > 1
    }

    var body: some View {
        ZStack {
            // The surround reaches the screen's edges; the controls stay inside the
            // safe area, clear of a notched display's camera housing.
            ColorRole.overlaySurround.ignoresSafeArea()

            VStack(spacing: 8) {
                topBar
                HStack(spacing: 2) {
                    labelledPane(item: selectItem, image: selectImage, description: descriptions.select, isCandidate: false)
                    labelledPane(
                        item: candidateItem, image: candidateImage, description: descriptions.candidate, isCandidate: true
                    )
                }
                hintBar
            }
            .padding(12)
        }
        .background { WindowAccessor { hostWindow.window = $0 } }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { viewFrame = geo.frame(in: .global) }
                    .onChange(of: geo.frame(in: .global)) { _, new in viewFrame = new }
            }
        }
        // View ▸ Zoom In, Zoom Out, Actual Size and Zoom to Fit, on both panes.
        // Actual Size only when both images share a size: the panes share one scale.
        .focusedSceneValue(\.imageZoom, ImageZoomActions(zoom: $zoom, fit: fit, actualSize: fit.imagesShareASize))
        .onAppear { installMonitors() }
        .onDisappear { monitors.removeAll() }
        // Each restarts per item, so a slow earlier load can't land over a newer one.
        .task(id: selectItem.id) {
            selectImage = nil
            let img = await decode(selectItem)
            if !Task.isCancelled {
                selectImage = img
            }
        }
        .task(id: candidateItem.id) {
            candidateImage = nil
            let img = await decode(candidateItem)
            if !Task.isCancelled {
                candidateImage = img
            }
        }
        .onChange(of: selectItem.id) { _, _ in zoom.reset() }
        .onChange(of: candidateItem.id) { _, _ in zoom.reset() }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { onDismiss() } label: {
                Image(systemName: Symbol.close)
                    .font(.title3).symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.iconButton)
            .accessibilityLabel("Close compare")

            Text("Compare").font(.headline).foregroundStyle(.primary)

            Spacer()

            Button { onSwap() } label: {
                // Pill chrome belongs inside the label: applied after .buttonStyle it
                // would draw a large capsule whose only clickable part is the text.
                Label("Make Select", systemImage: "arrow.left.arrow.right")
                    .font(.callout)
                    .padding(.horizontal, 10)
                    .frame(minHeight: IconButtonMetrics.size)
                    // Regular glass: the top row sits over the flat surround, not the images,
                    // where clear glass would have no body (HIG-W3-24).
                    .glassEffect(.regular, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .help("Promote the candidate to the select (⏎)")

            if canCycle {
                HStack(spacing: 8) {
                    Button { cycle(-1) } label: { Image(systemName: Symbol.previous) }
                        .buttonStyle(.iconButton).foregroundStyle(.primary)
                        .accessibilityLabel("Previous candidate")
                    if let candidatePosition {
                        Text("\(candidatePosition) / \(candidateCount)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Button { cycle(1) } label: { Image(systemName: Symbol.next) }
                        .buttonStyle(.iconButton).foregroundStyle(.primary)
                        .accessibilityLabel("Next candidate")
                }
            }

            if zoom.isZoomed {
                if let readout = zoom.readout(in: fit, allLoaded: selectImage != nil && candidateImage != nil) {
                    ZoomReadoutText(readout: readout)
                }
                Button { zoom.reset() } label: {
                    Label("Fit", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.callout)
                        .frame(minHeight: IconButtonMetrics.size)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
    }

    private var hintBar: some View {
        Text("""
        ←/→ cycle candidate · ⏎ make select · P pick · X reject · 0–5 rate candidate · \
        scroll to pan · ⌘-scroll to zoom · Esc close
        """)
        .font(.caption2).foregroundStyle(.secondary)
    }

    /// Both panes share one offset and have the same size, so the Select pane's
    /// frame stands for both, and each image can pan to its own edges.
    private var fit: ImageZoomState.Fit {
        ImageZoomState.Fit(
            images: [selectImage, candidateImage].compactMap { $0?.pixelSize },
            frame: selectFrame,
            padding: Self.imagePadding
        )
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { zoom.pan(by: $0.translation, in: fit) }
            .onEnded { _ in zoom.endPan(in: fit) }
    }

    // MARK: - Pane

    /// One side with its badge row above it, on the surround: over the image, a
    /// light picture washed the badge, flag and stars out.
    private func labelledPane(item: GalleryItem, image: NSImage?, description: String, isCandidate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            paneBadge(item: item, isCandidate: isCandidate)
            pane(item: item, image: image, description: description, isCandidate: isCandidate)
        }
    }

    /// One side: the Select image (selected colour) or the Candidate (label colour).
    /// Both outlines are 2pt: the edge is the only cue for which pane is which.
    private func pane(item: GalleryItem, image: NSImage?, description: String, isCandidate: Bool) -> some View {
        // Not key, Select goes grey with its chip, as the gallery's selection does.
        let selected = activeState == .key ? ColorRole.selected : Color(nsColor: .secondaryLabelColor)
        let tint = isCandidate ? Color(nsColor: .labelColor) : selected
        return ZStack {
            ColorRole.imageWell
            GeometryReader { geo in
                Group {
                    if let image {
                        Image(nsImage: image)
                            .resizable().scaledToFit()
                            .accessibilityLabel(description)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(Self.imagePadding)
                            .scaleEffect(zoom.scale, anchor: .center)
                            .offset(zoom.offset)
                            // Drag out only at fit: zoomed, a drag pans both panes, and the two would fight.
                            .dragsOut(path: item.path, removeSettings: settings.removeSettingsWhenSharing, enabled: !zoom.isZoomed)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .onAppear {
                    if !isCandidate {
                        selectFrame = geo.frame(in: .global)
                    }
                }
                .onChange(of: geo.frame(in: .global)) { _, new in
                    if !isCandidate {
                        selectFrame = new
                    }
                }
            }
            .gesture(zoom.isZoomed ? panGesture : nil)
            // A double-click closes, as in the viewer.
            .onTapGesture(count: 2) { onDismiss() }
            .contextMenu { paneMenu(isCandidate: isCandidate) }
        }
        .clipped()
        .overlay(
            RoundedRectangle(cornerRadius: Radius.container)
                .strokeBorder(tint, lineWidth: 2)
        )
    }

    private func paneBadge(item: GalleryItem, isCandidate: Bool) -> some View {
        HStack(spacing: 8) {
            let label = Text(isCandidate ? "Candidate" : "Select").font(.caption.weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 3)
            if isCandidate {
                // Neutral: orange is Warning's alone.
                label.foregroundStyle(.primary).imageBadge()
            } else {
                label.selectionChip(isOn: true, in: Capsule())
            }
            flagStarReadout(item: item)
        }
        // One height for both rows, flagged or not, so the panes stay level.
        .frame(minHeight: 22)
    }

    /// The flag and stars on the dark badge material, as on the gallery's thumbnails:
    /// the rating hue has too little contrast against the Light surround on its own.
    @ViewBuilder
    private func flagStarReadout(item: GalleryItem) -> some View {
        if item.flag != nil || item.rating > 0 {
            HStack(spacing: 6) {
                switch item.flag {
                case .pick: Image(systemName: "flag.fill").foregroundStyle(ColorRole.pick)
                case .reject: Image(systemName: "xmark").foregroundStyle(ColorRole.reject)
                case nil: EmptyView()
                }
                if item.rating > 0 {
                    HStack(spacing: 1) {
                        ForEach(0 ..< item.rating, id: \.self) { _ in
                            Image(systemName: "star.fill").foregroundStyle(ColorRole.rating)
                        }
                    }
                }
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 4)
            .imageBadge()
        }
    }

    /// The keys' actions for the pointer (HIG-W7-12), and the image's file
    /// commands. Flags and stars go to the candidate, as the keys do, so only its
    /// pane offers them.
    private func paneMenu(isCandidate: Bool) -> some View {
        let item = isCandidate ? candidateItem : selectItem
        let file = ImageFileCommands(path: item.path, info: nil, settings: settings, gallery: gallery)
        var context = file.context(isCandidate ? .compareCandidate : .compareSelect)
        context.flag = item.flag
        context.rating = item.rating
        return ImageMenuView(sections: ImageMenuModel.sections(for: context), shareItems: file.shareItems) { action in
            command(for: action) ?? file.command(for: action)
        }
    }

    private func command(for action: ImageMenuAction) -> (() -> Void)? {
        switch action {
        // The menu sends only a change, so the toggle can't clear the flag chosen.
        case let .flag(newFlag): { onFlagCandidate(newFlag) }
        case let .rating(stars): { onRateCandidate(stars) }
        case .makeSelect: onSwap
        case .close: onDismiss
        default: nil
        }
    }

    // MARK: - Actions

    private func cycle(_ delta: Int) {
        zoom.reset()
        onCycleCandidate(delta)
    }

    // MARK: - Image loading

    /// Decodes `item` off the main actor. The caller drops the result when its task
    /// was cancelled: another item took the pane while this one decoded.
    private func decode(_ item: GalleryItem) async -> NSImage? {
        let url = item.url
        return await Task.detached(priority: .userInitiated) { NSImage(contentsOf: url) }.value
    }

    // MARK: - Event monitors

    /// Zoom is linked across both panes and centred, so the pointer only has to be
    /// somewhere over the view.
    private func installMonitors() {
        guard !monitors.isInstalled else { return }
        monitors.addKeys(host: hostWindow) { handleKey($0) }
        monitors.addZoomAndPan(
            host: hostWindow,
            over: { viewFrame },
            onZoom: { factor, _ in zoom.zoom(by: factor, toward: nil, in: fit) },
            onPan: { delta in zoom.scroll(by: delta, in: fit) }
        )
    }

    /// Listed in `KeyboardShortcutCatalog.compareView`, at the end of this file.
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        // ⌘, ⌥ and ⌃ combinations are the menus' and the system's (HIG-W7-11).
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return event }
        // Return / Enter on a focused button is the button's.
        if event.keyCode == 36 || event.keyCode == 76, OverlayKeys.focusedControlOwnsKey(in: hostWindow.window) {
            return event
        }
        switch event.keyCode {
        case 53: onDismiss(); return nil // Escape
        case 123, 124: // ← / →, in reading order
            if canCycle, let step = ArrowStep.step(keyCode: event.keyCode, layoutDirection: layoutDirection) {
                cycle(step)
            }
            return nil
        case 36, 76, 126: onSwap(); return nil // Return / Enter / Up → make select
        default: break
        }
        switch CullKey(event) {
        case let .flag(flag): onFlagCandidate(flag)
        case let .rating(stars): onRateCandidate(stars)
        case nil: return event
        }
        return nil
    }
}

extension KeyboardShortcutCatalog {
    static let compareView = Section("Compare View", [
        Entry("Show the previous or next candidate", ["←"], ["→"]),
        Entry("Make the candidate the select", ["↵"], ["⌤"], ["↑"]),
        Entry("Flag the candidate as pick", ["P"]),
        Entry("Reject the candidate", ["X"]),
        Entry("Remove the candidate's flag", ["U"]),
        Entry("Set the candidate's star rating", ["0–5"]),
        Entry("Pan a zoomed pair", [scrollGesture]),
        Entry("Zoom", ["⌘", scrollGesture], [pinchGesture]),
        Entry("Zoom in", zoomIn),
        Entry("Zoom out", zoomOut),
        Entry("Actual size", actualSize),
        Entry("Zoom to fit", zoomToFit),
        Entry("Close", ["⎋"], [doubleClickGesture]),
    ])
}
