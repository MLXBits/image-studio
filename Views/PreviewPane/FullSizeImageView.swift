import SwiftUI

// MARK: - Full-size image overlay (shown in-place, no sheet window)

struct FullSizeImageView: View {
    private static let imagePadding: CGFloat = 20
    /// Fullscreen media chrome, deliberately larger than `IconButtonMetrics.size`: the
    /// arrows float over the image with nothing adjacent to crowd them, and this is the
    /// one control in the app that was already above the standard. The standard is a
    /// floor, not a cap — do not copy this value into panel or row buttons.
    private static let navButtonSize: CGFloat = 44

    let image: NSImage
    /// The image's file in the library, when it has one: what a drag out hands over.
    var imagePath: String?
    /// What VoiceOver says for the image (``ImageMetadataInfo/imageDescription``).
    var imageDescription: String?
    /// The shown image's prompt and seed, for Copy Info; nil when it has none.
    var info: ImageMetadataInfo?
    let onDismiss: () -> Void
    var hasPrev: Bool = false
    var hasNext: Bool = false
    var onNavigatePrev: (() -> Void)?
    var onNavigateNext: (() -> Void)?
    // Culling: current verdict for the shown image, plus callbacks to change it.
    // When these are nil the overlay is a plain viewer: the image isn't in the gallery.
    var flag: PickFlag?
    var rating: Int = 0
    var onFlag: ((PickFlag?) -> Void)?
    var onRating: ((Int) -> Void)?

    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var monitors = EventMonitors()
    @State private var hostWindow = WindowRef()
    @State private var chromeVisible: Bool = true
    @State private var hideTask: Task<Void, Never>?
    @State private var zoom = ImageZoomState()
    @State private var containerFrame: CGRect = .zero
    /// The shown image's size, kept in state: the zoom and pan monitors are
    /// installed once, and `image` as they captured it goes stale on ← and →.
    @State private var imageSize: CGSize = .zero

    var body: some View {
        ZStack {
            // The surround and the image own the whole screen, including the strip
            // the toolbar sits in. The chrome stays inside the safe area: clear of
            // a notched display's camera band, and of the traffic lights while the
            // window is still windowed.
            ColorRole.overlaySurround.ignoresSafeArea()

            GeometryReader { geo in
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel(imageDescription ?? String(localized: "Image"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(Self.imagePadding)
                    .scaleEffect(zoom.scale, anchor: .center)
                    .offset(zoom.offset)
                    .gesture(zoom.isZoomed ? panGesture : nil)
                    // Drag out only at fit: zoomed, a drag pans, and the two would fight.
                    .dragsOut(path: imagePath, removeSettings: settings.removeSettingsWhenSharing, enabled: !zoom.isZoomed)
                    // A double-click opens the viewer, so one closes it, zoomed or not.
                    .onTapGesture(count: 2) { onDismiss() }
                    // A tap shows the controls, or hides them, as on a touch display
                    // where there's no hover to bring them back (HIG-W7-12).
                    .onTapGesture { toggleChrome() }
                    .contextMenu { contextMenuItems }
                    .onAppear { containerFrame = geo.frame(in: .global) }
                    .onChange(of: geo.frame(in: .global)) { _, new in containerFrame = new }
            }
            .ignoresSafeArea()

            // Close at top-leading, as in Compare and macOS windows; the zoom
            // readout at top-trailing while zoomed. Both fade with the chrome.
            VStack {
                HStack {
                    Button { onDismiss() } label: {
                        // On a disc of clear glass and dimming, as the nav arrows are,
                        // so the bare glyph reads over a bright image.
                        Image(systemName: Symbol.close)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: IconButtonMetrics.size, height: IconButtonMetrics.size)
                            .glassEffect(.clear, in: Circle())
                            .mediaDimming(in: Circle())
                    }
                    .buttonStyle(.iconButton)
                    .accessibilityLabel("Close")
                    // Insets the button from the corner — the hit area is the style's
                    // 28pt frame, not this padding.
                    .padding(8)
                    Spacer()
                    if let readout = zoom.readout(in: fit) {
                        ZoomReadoutText(readout: readout)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .glassEffect(.clear, in: Capsule())
                            .mediaDimming(in: Capsule())
                            .padding(8)
                    }
                }
                Spacer()
            }
            .opacity(chromeVisible ? 1 : 0)
            .animation(.easeOut(duration: 0.5), value: chromeVisible)

            // Navigation arrows — vertically centered, fade with chrome
            if hasPrev || hasNext {
                HStack(spacing: 0) {
                    if hasPrev {
                        navButton(Symbol.previous, label: "Previous image", prev: true)
                            .padding(.leading, 20)
                    }
                    Spacer()
                    if hasNext {
                        navButton(Symbol.next, label: "Next image", prev: false)
                            .padding(.trailing, 20)
                    }
                }
                .frame(maxWidth: .infinity)
                .opacity(chromeVisible ? 1 : 0)
                .animation(.easeOut(duration: 0.5), value: chromeVisible)
            }

            // Culling status pill + key hint — bottom-center, fades with chrome.
            if onFlag != nil || onRating != nil {
                VStack(spacing: 6) {
                    Spacer()
                    cullPill
                    Text("P pick · X reject · U unflag · 0–5 rate · ←/→ navigate · scroll to pan · ⌘-scroll to zoom")
                        .font(.caption2).foregroundStyle(.secondary)
                        // A zoomed image can sit under the hint.
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .glassEffect(.regular, in: Capsule())
                }
                .opacity(chromeVisible ? 1 : 0)
                .animation(.easeOut(duration: 0.5), value: chromeVisible)
                .padding(.bottom, 20)
            }
        }
        .onContinuousHover { phase in
            if case .active = phase {
                showChrome()
            }
        }
        .background { WindowAccessor { hostWindow.window = $0 } }
        .focusedSceneValue(\.imageZoom, ImageZoomActions(zoom: $zoom, fit: fit))
        .onAppear {
            imageSize = image.pixelSize
            installMonitors()
            scheduleHide()
        }
        .onChange(of: image) { _, new in imageSize = new.pixelSize }
        .onDisappear {
            monitors.removeAll()
            hideTask?.cancel()
        }
    }

    // MARK: - Culling status pill

    /// The keys' pick, reject and stars as buttons, for the pointer and touch.
    private var cullPill: some View {
        CullControls(
            flag: flag, rating: rating,
            onSetFlag: { newFlag in
                showChrome()
                onFlag?(newFlag)
            },
            onSetRating: { stars in
                showChrome()
                onRating?(stars)
            }
        )
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 2)
        // Clear glass over media (HIG-W3-24), on the HIG's dimming layer.
        .glassEffect(.clear, in: Capsule())
        .mediaDimming(in: Capsule())
    }

    /// The image menu: the pill's and the keys' actions, for the pointer and
    /// assistive apps, and the file's commands.
    private var contextMenuItems: some View {
        let file = imagePath.map { ImageFileCommands(path: $0, info: info, settings: settings, gallery: gallery) }
        var context = file?.context(.viewer) ?? ImageMenuContext(surface: .viewer)
        context.canCull = onFlag != nil
        context.flag = flag
        context.rating = rating
        return ImageMenuView(sections: ImageMenuModel.sections(for: context), shareItems: file?.shareItems ?? []) { action in
            command(for: action) ?? file?.command(for: action)
        }
    }

    // MARK: - Zoom & pan

    private var fit: ImageZoomState.Fit {
        ImageZoomState.Fit(images: [imageSize], frame: containerFrame, padding: Self.imagePadding)
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                zoom.pan(by: value.translation, in: fit)
                showChrome()
            }
            .onEnded { _ in zoom.endPan(in: fit) }
    }

    private func command(for action: ImageMenuAction) -> (() -> Void)? {
        switch action {
        // The menu sends only a change, so onFlag's toggle can't clear the flag chosen.
        case let .flag(newFlag): onFlag.map { set in { set(newFlag) } }
        case let .rating(stars): onRating.map { set in { set(stars) } }
        case .close: onDismiss
        default: nil
        }
    }

    /// A prev/next arrow. Fullscreen media chrome at `navButtonSize`, not the 28pt standard.
    private func navButton(_ systemImage: String, label: String, prev: Bool) -> some View {
        Button { navigate(prev: prev) } label: {
            Image(systemName: systemImage)
                // swiftlint:disable:next fixed_font_size
                .font(.system(size: 20, weight: .medium)) // media chrome, sized to its 44pt target
                .foregroundStyle(.primary)
                .frame(width: Self.navButtonSize, height: Self.navButtonSize)
                .glassEffect(.clear, in: Circle())
                .mediaDimming(in: Circle())
        }
        .buttonStyle(IconButtonStyle(side: Self.navButtonSize, circular: true))
        .accessibilityLabel(label)
    }

    // MARK: - Chrome

    private func showChrome() {
        chromeVisible = true
        scheduleHide()
    }

    private func toggleChrome() {
        if chromeVisible {
            hideTask?.cancel()
            chromeVisible = false
        } else {
            showChrome()
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(2.5))
                chromeVisible = false
            } catch {
                // Cancelled — leave chrome visible
            }
        }
    }

    // MARK: - Event monitors

    private func installMonitors() {
        guard !monitors.isInstalled else { return }
        monitors.addKeys(host: hostWindow) { handleKey($0) }
        monitors.addZoomAndPan(
            host: hostWindow,
            over: { containerFrame },
            onZoom: { factor, pointer in
                showChrome()
                zoom.zoom(by: factor, toward: pointer, in: fit)
            },
            onPan: { delta in zoom.scroll(by: delta, in: fit) }
        )
    }

    /// Handles keys while the overlay is up. Arrow keys drive *linear* prev/next
    /// through the gallery (not the grid's row-aware 2D navigation), so the right
    /// arrow advances past a row's edge to the next image. Culling keys mirror the
    /// grid: p/x/u flag, 0–5 rate, with pick/reject auto-advancing to the next image.
    /// Listed in `KeyboardShortcutCatalog.fullSizeView`, at the end of this file.
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        // ⌘, ⌥ and ⌃ combinations are the menus' and the system's: ⌘← and ⌘→,
        // and View ▸ Zoom In, pass through (HIG-W7-11).
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return event }
        // Space, as in Photos, which opens the viewer from the grid. A held key
        // closes it once; with Full Keyboard Access, Space presses a focused button.
        if event.keyCode == 49 {
            if OverlayKeys.focusedControlOwnsKey(in: hostWindow.window) {
                return event
            }
            if !event.isARepeat {
                onDismiss()
            }
            return nil
        }
        // Consumed: prevents the system from exiting tiled/zoomed window state.
        if event.keyCode == 53 {
            onDismiss()
            return nil
        }
        if let step = ArrowStep.step(keyCode: event.keyCode, layoutDirection: layoutDirection) {
            navigate(prev: step < 0); return nil
        }
        // Culling keys — only when this overlay owns a gallery item (callbacks set).
        guard onFlag != nil || onRating != nil, let key = CullKey(event) else { return event }
        showChrome()
        switch key {
        case let .flag(flag):
            onFlag?(flag)
            if flag != nil {
                advanceIfPossible()
            }
        case let .rating(stars):
            onRating?(stars)
        }
        return nil
    }

    private func navigate(prev: Bool) {
        // Don't gate on hasPrev/hasNext here: this runs inside the key monitor's closure,
        // which captured the view as it was when fullscreen opened, so those booleans are
        // frozen at their open-time values and go stale as the selection moves. The
        // parent's navigateGallery clamps at both ends (a no-op at the edge), so an
        // unconditional call is safe. (The on-screen arrow buttons still use live values.)
        showChrome()
        zoom.reset()
        if prev {
            onNavigatePrev?()
        } else {
            onNavigateNext?()
        }
    }

    /// Auto-advance after a pick/reject, matching Lightroom's cull rhythm.
    private func advanceIfPossible() {
        // See navigate(prev:) — rely on the bounds-safe parent instead of the stale hasNext.
        zoom.reset()
        onNavigateNext?()
    }
}

extension KeyboardShortcutCatalog {
    static let fullSizeView = Section("Full-Size View", [
        Entry("Previous image", ["←"]),
        Entry("Next image", ["→"]),
        Entry("Flag as pick, then show the next image", ["P"]),
        Entry("Reject, then show the next image", ["X"]),
        Entry("Remove the flag", ["U"]),
        Entry("Set the star rating", ["0–5"]),
        Entry("Pan a zoomed image", [scrollGesture]),
        Entry("Zoom", ["⌘", scrollGesture], [pinchGesture]),
        Entry("Zoom in", zoomIn),
        Entry("Zoom out", zoomOut),
        Entry("Actual size", actualSize),
        Entry("Zoom to fit", zoomToFit),
        Entry("Close", ["⎋"], [spaceKey], [doubleClickGesture]),
    ])

    /// Key and gesture names the lists show as keycaps.
    static var spaceKey: String {
        String(localized: "Space", comment: "Keyboard Shortcuts: the space bar")
    }

    static var scrollGesture: String {
        String(localized: "Scroll", comment: "Keyboard Shortcuts: a scroll-wheel or two-finger scroll")
    }

    static var doubleClickGesture: String {
        String(localized: "Double-click", comment: "Keyboard Shortcuts: a double-click on the image")
    }

    static var pinchGesture: String {
        String(localized: "Pinch", comment: "Keyboard Shortcuts: a trackpad pinch")
    }

    static let zoomIn = Binding(key: "=", modifiers: .command)
    static let zoomOut = Binding(key: "-", modifiers: .command)
    static let actualSize = Binding(key: "0", modifiers: .command)
    static let zoomToFit = Binding(key: "9", modifiers: .command)
}
