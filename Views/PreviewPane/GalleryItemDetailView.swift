import AppKit
import SwiftUI

struct GalleryItemDetailView: View {
    /// Where the context menu's commands come from. Either way they act on the
    /// shown image alone (Ruling 13): the selection can hold images out of sight.
    private enum MenuSource {
        /// The gallery's, built for this image: every entry, with the gallery's
        /// undo, confirmations and selection upkeep.
        case gallery(GalleryMenuActions)
        /// This pane's own, while the gallery offers none (another window is in
        /// front, or one of the gallery's dialogs is up). Compare, Move To, Remove
        /// Prompt and Settings and Move to Trash need the gallery, so they are disabled.
        case pane
    }

    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery
    /// The gallery's commands on one image, which it publishes for this pane.
    @FocusedValue(\.galleryItemMenu) private var galleryItemMenu

    let item: GalleryItem
    /// Remix or Apply Settings, for an image of any family.
    let onReplay: (AnySidecar, ReplayMode) -> Void
    /// The active family's source-image item, or nil when it has no source input.
    let sourceImage: SourceImageAction?
    var onEditBoxesOverImage: ((Ideogram4Metadata, NSImage) -> Void)?
    /// Opens the viewer on the image, with what VoiceOver says for it.
    var onShowFullSize: ((NSImage, String, String?) -> Void)?
    var onSetFlag: ((PickFlag?) -> Void)?
    var onSetRating: ((Int) -> Void)?
    var onUpscale: ((String) -> Void)?

    @State private var image: NSImage?
    @State private var showingLog: Bool = false

    private var menuSource: MenuSource {
        galleryItemMenu.map { .gallery($0.actions(item)) } ?? .pane
    }

    var body: some View {
        let info = ImageMetadataInfo(galleryItem: item)
        VStack(spacing: 0) {
            ZStack {
                ColorRole.imageWell
                if let img = image {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .accessibilityLabel(info.imageDescription)
                        .dragsOut(path: item.path, removeSettings: settings.removeSettingsWhenSharing)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Radius.container))
            .padding(ImageWell.inset)
            .onTapGesture(count: 2) {
                if let img = image {
                    onShowFullSize?(img, info.imageDescription, item.path)
                }
            }
            .contextMenu { contextMenu(info) }

            if onSetFlag != nil || onSetRating != nil {
                cullControlRow
                Divider()
            }

            ImageMetadataPanel(
                info: info,
                onApplySettings: replay(.applySettings),
                onRemix: replay(.remix),
                sourceImage: sourceImage,
                onEditBoxes: editBoxesAction,
                onRevealInFinder: {
                    NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
                },
                onShowLog: info.log != nil ? { showingLog = true } : nil,
                onUpscale: onUpscale.map { fn in { fn(item.path) } }
            )
        }
        // Restarts per item, so a slow earlier load can't land over a newer one.
        .task(id: item.id) { await loadImage() }
        .sheet(isPresented: $showingLog) { LogSheet(title: "Generation Log", text: info.log ?? "") }
        // Image ▸ Show Log and Adjust Boxes (HIG-W2-05).
        // Nil while the log is up: the sheet has the window.
        .focusedSceneValue(\.imageDetail, showingLog ? nil : ImageDetailActions(
            showLog: info.log != nil ? { showingLog = true } : nil,
            adjustBoxes: editBoxesAction
        ))
    }

    /// Interactive cull row: the keyboard's pick, reject and stars for mouse users.
    private var cullControlRow: some View {
        HStack(spacing: 8) {
            CullControls(
                flag: item.flag, rating: item.rating,
                onSetFlag: { onSetFlag?($0) }, onSetRating: { onSetRating?($0) }
            )
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 2)
    }

    /// "Adjust Boxes" closure — available only for Ideogram images once the image
    /// has loaded, so the boxes can be overlaid on it.
    private var editBoxesAction: (() -> Void)? {
        guard case let .ideogram4(meta) = item.sidecar, let img = image else { return nil }
        return { onEditBoxesOverImage?(meta, img) }
    }

    /// The image menu, on this image alone.
    private func contextMenu(_ info: ImageMetadataInfo) -> some View {
        let file = ImageFileCommands(path: item.path, info: info, settings: settings, gallery: gallery)
        let source = menuSource
        var context = switch source {
        case let .gallery(actions): ImageMenuContext(.detail, gallery: actions)
        case .pane: ImageMenuContext(
                surface: .detail, hasPrompt: !info.prompt.isEmpty, hasSeed: info.seed != nil,
                canReplay: item.replaySidecar != nil, sourceTitle: sourceImage?.input.title,
                movingBoards: [item.board], flag: item.flag, rating: item.rating
            )
        }
        context.hasLog = info.log != nil
        context.canAdjustBoxes = editBoxesAction != nil
        return ImageMenuView(sections: ImageMenuModel.sections(for: context), shareItems: file.shareItems) { action in
            switch source {
            case let .gallery(actions): command(for: action, info: info) ?? actions.command(for: action)
            case .pane: command(for: action, info: info) ?? paneCommand(for: action, file: file)
            }
        }
    }

    /// What this pane runs itself, in either mode.
    private func command(for action: ImageMenuAction, info: ImageMetadataInfo) -> (() -> Void)? {
        switch action {
        case .viewFullSize: image.map { img in { onShowFullSize?(img, info.imageDescription, item.path) } }
        case .showLog: info.log == nil ? nil : { showingLog = true }
        case .adjustBoxes: editBoxesAction
        default: nil
        }
    }

    /// The `.pane` mode's commands: this pane's callbacks and the file's.
    private func paneCommand(for action: ImageMenuAction, file: ImageFileCommands) -> (() -> Void)? {
        switch action {
        case let .flag(flag): onSetFlag.map { set in { set(flag) } }
        case let .rating(rating): onSetRating.map { set in { set(rating) } }
        case .applySettings: replay(.applySettings)
        case .remix: replay(.remix)
        case .useAsSource: sourceImage.map { source in { source.use(item.path) } }
        case .upscale: onUpscale.map { upscale in { upscale(item.path) } }
        default: file.command(for: action)
        }
    }

    /// A `mode` replay of this image's settings, when it has some to replay.
    private func replay(_ mode: ReplayMode) -> (() -> Void)? {
        guard let sidecar = item.replaySidecar else { return nil }
        return { onReplay(sidecar, mode) }
    }

    private func loadImage() async {
        image = nil
        let url = item.url
        let img = await Task.detached(priority: .userInitiated) { NSImage(contentsOf: url) }.value
        // Another item took over while this one decoded: its image and description
        // must stay together.
        guard !Task.isCancelled else { return }
        image = img
    }
}
