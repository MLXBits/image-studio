import AppKit
import SwiftUI

struct GalleryItemDetailView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(GalleryStore.self) private var gallery
    /// The gallery's commands on its selection, which this image previews.
    @FocusedValue(\.galleryMenu) private var galleryMenu
    @FocusedValue(\.newGroup) private var newFolder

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

    /// The gallery's commands, on the selection through this image, as the Image
    /// menu runs them. Nil while the gallery offers none: another window is in
    /// front, or one of the gallery's dialogs is up.
    private var galleryActions: GalleryMenuActions? {
        guard let galleryMenu, galleryMenu.item.id == item.id else { return nil }
        return galleryMenu
    }

    var body: some View {
        let info = ImageMetadataInfo(galleryItem: item)
        VStack(spacing: 0) {
            ZStack {
                Color.black.opacity(0.05)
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
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding()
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

    /// The image menu. Through the gallery's commands while it offers them; until
    /// then, on this image alone, with what needs the gallery disabled.
    private func contextMenu(_ info: ImageMetadataInfo) -> some View {
        let file = ImageFileCommands(path: item.path, info: info, settings: settings, gallery: gallery)
        var context = galleryActions.map { ImageMenuContext(.detail, gallery: $0) } ?? ImageMenuContext(
            surface: .detail, hasPrompt: !info.prompt.isEmpty, hasSeed: info.seed != nil,
            canReplay: item.replaySidecar != nil, sourceTitle: sourceImage?.input.title,
            movingBoards: [item.board], flag: item.flag, rating: item.rating
        )
        context.hasLog = info.log != nil
        context.canAdjustBoxes = editBoxesAction != nil
        return ImageMenuView(
            sections: ImageMenuModel.sections(for: context),
            shareItems: galleryActions?.shareItems ?? file.shareItems
        ) { action in
            command(for: action, info: info) ?? galleryActions?.command(for: action) ?? ownCommand(for: action, file: file)
        }
    }

    /// What this pane runs itself, whoever else offers the rest.
    private func command(for action: ImageMenuAction, info: ImageMetadataInfo) -> (() -> Void)? {
        switch action {
        case .viewFullSize: image.map { img in { onShowFullSize?(img, info.imageDescription, item.path) } }
        case .showLog: info.log == nil ? nil : { showingLog = true }
        case .adjustBoxes: editBoxesAction
        case .newFolder: galleryActions == nil ? nil : newFolder.map { action in { action.perform() } }
        default: nil
        }
    }

    /// This image's own commands, for when the gallery offers none.
    private func ownCommand(for action: ImageMenuAction, file: ImageFileCommands) -> (() -> Void)? {
        guard galleryActions == nil else { return nil }
        switch action {
        case let .flag(flag): return onSetFlag.map { set in { set(flag) } }
        case let .rating(rating): return onSetRating.map { set in { set(rating) } }
        case .applySettings: return replay(.applySettings)
        case .remix: return replay(.remix)
        case .useAsSource: return sourceImage.map { source in { source.use(item.path) } }
        case .upscale: return onUpscale.map { upscale in { upscale(item.path) } }
        default: return file.command(for: action)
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
