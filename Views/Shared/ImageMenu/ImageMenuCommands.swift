import AppKit

// MARK: - Gallery images

extension ImageMenuContext {
    /// The menu on gallery images: the ones `actions` acts on, which it lists as
    /// its share items.
    init(_ surface: ImageMenuSurface, gallery actions: GalleryMenuActions) {
        self.init(
            surface: surface,
            count: actions.shareItems.count,
            hasPrompt: actions.copyPrompt != nil,
            hasSeed: actions.copySeed != nil,
            canReplay: actions.applySettings != nil,
            sourceTitle: actions.sourceImage?.input.title,
            boards: actions.boards,
            movingBoards: actions.selectedBoards,
            flag: actions.item.flag,
            rating: actions.item.rating
        )
    }
}

extension GalleryMenuActions {
    /// The gallery's command for `action`, as the Image menu runs it. Nil for
    /// what the gallery doesn't run (View Full Size, Share, New Folder…, Show Log,
    /// Adjust Boxes…, Compare's own entries): the surface supplies those.
    func command(for action: ImageMenuAction) -> (() -> Void)? {
        switch action {
        case .copyImage: copyImages
        case .copyPrompt: copyPrompt
        case .copySeed: copySeed
        case .copyRelativePath: { copyPaths(true) }
        case .copyAbsolutePath: { copyPaths(false) }
        case .export: export
        case let .flag(flag): { setFlag(flag) }
        case let .rating(rating): { setRating(rating) }
        case .compare: compare
        case .applySettings: applySettings
        case .remix: remix
        case .useAsSource: sourceImage.map { source in { source.use(item.path) } }
        case .upscale: upscale
        case let .moveTo(board): { moveTo(board) }
        case .showInFinder: revealInFinder
        case .removePromptAndSettings: stripMetadata
        case .moveToTrash: moveToTrash
        case .viewFullSize, .share, .makeSelect, .newFolder, .showLog, .adjustBoxes, .close: nil
        }
    }
}

// MARK: - One image by its file

/// The commands a menu runs on one image's file, as the grid runs them on a
/// gallery image: for the job preview, the viewer and Compare, which show an
/// image by its path.
struct ImageFileCommands {
    /// Export… for `paths`, with the gallery's alert for any that failed.
    static func export(_ paths: [String], settings: AppSettings, gallery: GalleryStore) {
        Task {
            let failed = await ExportPanel.run(paths: paths, settings: settings)
            if !failed.isEmpty {
                gallery.alert = GalleryMessages.exportFailed(failed)
            }
        }
    }

    let path: String
    /// Where Copy Info's prompt and seed come from; nil when the image has none.
    let info: ImageMetadataInfo?
    let settings: AppSettings
    /// Shows an export that failed.
    let gallery: GalleryStore

    var shareItems: [OutgoingImage] {
        [OutgoingImage(path: path, removeSettings: settings.removeSettingsWhenSharing)]
    }

    /// The command for `action`; nil for one that needs more than the file.
    func command(for action: ImageMenuAction) -> (() -> Void)? {
        switch action {
        case .copyImage:
            { ImagePasteboard.copyImages(atPaths: [path], removeSettings: settings.removeSettingsWhenSharing) }
        case .copyPrompt:
            info.flatMap { info in info.prompt.isEmpty ? nil : { PathCopy.copy(info.prompt) } }
        case .copySeed:
            info?.seed.map { seed in { PathCopy.copy(String(seed)) } }
        case .copyRelativePath:
            { PathCopy.copy(PathCopy.relative(path, to: settings.outputDir)) }
        case .copyAbsolutePath:
            { PathCopy.copy(path) }
        case .export:
            { Self.export([path], settings: settings, gallery: gallery) }
        case .showInFinder:
            { NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "") }
        default:
            nil
        }
    }

    /// The menu's context with what the file and its info tell.
    func context(_ surface: ImageMenuSurface) -> ImageMenuContext {
        ImageMenuContext(
            surface: surface,
            hasPrompt: info.map { !$0.prompt.isEmpty } ?? false,
            hasSeed: info?.seed != nil
        )
    }
}
