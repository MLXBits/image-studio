import Foundation

/// The image surfaces that have a context menu. Each takes its own part of the
/// one menu (HIG-W6-05, HIG-W6-06).
nonisolated enum ImageMenuSurface {
    case grid, detail, jobPreview, viewer, compareSelect, compareCandidate
}

/// What a menu entry does. Each renderer maps it to its surface's callbacks.
nonisolated enum ImageMenuAction: Hashable {
    case viewFullSize, copyImage, copyPrompt, copySeed, copyRelativePath, copyAbsolutePath
    case share, export, flag(PickFlag?), rating(Int), compare, makeSelect
    case applySettings, remix, useAsSource, upscale, moveTo(String), newFolder
    case showInFinder, removePromptAndSettings, moveToTrash, showLog, adjustBoxes, close
}

/// One line of an image menu: a command, a submenu (`children`), or a separator
/// inside a submenu.
nonisolated struct ImageMenuEntry: Identifiable {
    /// Nil for a submenu and for a separator.
    let action: ImageMenuAction?
    let title: String
    /// Only Copy Image, Share and Move to Trash have one.
    let systemImage: String?
    let children: [Self]
    /// A choice in the Flag or Rating submenu: checked at the image's current value.
    /// Nil for anything else.
    let isChecked: Bool?
    var id: String

    /// A line between groups inside a submenu. Sections divide the menu itself.
    var isSeparator: Bool {
        action == nil && children.isEmpty
    }
}

/// What a surface knows about the images its menu acts on.
nonisolated struct ImageMenuContext {
    var surface: ImageMenuSurface
    /// How many images the commands act on: the selection, when the menu is on a
    /// selected image.
    var count = 1
    var hasPrompt = false
    var hasSeed = false
    /// The image has settings to replay: Apply Settings and Remix with New Seed.
    var canReplay = false
    var hasLog = false
    var canAdjustBoxes = false
    /// False on the viewer when it shows an image the gallery doesn't hold: there
    /// is nothing to flag or rate.
    var canCull = true
    /// The active family's source input ("Use as Source" or its own name); nil
    /// when it has none.
    var sourceTitle: String?
    /// The folders a move can go to, "Default" among them.
    var boards: [String] = []
    /// The folders the images being moved are in now.
    var movingBoards: Set<String> = []
    var flag: PickFlag?
    var rating = 0
}

/// Which entries each surface's menu has, and their order. The grid's AppKit
/// menu and the SwiftUI context menus all read it.
nonisolated enum ImageMenuModel {
    /// The board every gallery has, listed first in Move To.
    static let defaultBoard = "Default"

    /// The menu's sections, in order; a renderer draws a separator between them.
    /// A section with nothing in it is left out.
    static func sections(for context: ImageMenuContext) -> [[ImageMenuEntry]] {
        let sections: [[ImageMenuEntry]] = switch context.surface {
        case .grid:
            [[viewFullSize] + copyAndShare(context), cull(context) + [compare], replay(context), file(context)]
        case .detail:
            [
                [viewFullSize] + copyAndShare(context), cull(context) + [compare],
                replay(context) + (context.canAdjustBoxes ? [adjustBoxes] : []),
                file(context), log(context),
            ]
        case .jobPreview:
            [copyAndShare(context), replay(context), [showInFinder(context)], log(context)]
        case .viewer:
            [copyAndShare(context), context.canCull ? cull(context) : [], [showInFinder(context)], [close(compare: false)]]
        case .compareCandidate:
            [cull(context) + [makeSelect], compareFile(context), [close(compare: true)]]
        case .compareSelect:
            [compareFile(context), [close(compare: true)]]
        }
        return sections.filter { !$0.isEmpty }
    }
}

// MARK: - Sections

nonisolated extension ImageMenuModel {
    /// Copy Image, Copy Info ▸, Share and Export….
    private static func copyAndShare(_ context: ImageMenuContext) -> [ImageMenuEntry] {
        [copyImage(context), copyInfo(context), share, export]
    }

    /// Flag ▸ and Rating ▸, checked at the image's own values.
    private static func cull(_ context: ImageMenuContext) -> [ImageMenuEntry] {
        let flags: [(PickFlag?, String)] = [
            (.pick, String(localized: "Pick", comment: "Flags an image as a pick: menu item and VoiceOver action")),
            (.reject, String(localized: "Reject", comment: "Flags images as rejects: a command, also its Edit ▸ Undo action name")),
            (nil, none),
        ]
        let flag = submenu(
            "flag",
            String(localized: "Flag", comment: "Image menus: the pick or reject submenu"),
            flags.map { value, title in
                choice(.flag(value), title, checked: context.flag == value)
            }
        )
        let ratings = (0 ... 5).map { stars in
            choice(.rating(stars), stars == 0 ? none : String(repeating: "★", count: stars), checked: context.rating == stars)
        }
        let rating = submenu("rating", String(localized: "Rating", comment: "Image menus: the star rating submenu"), ratings)
        return [flag, rating]
    }

    /// Apply Settings, Remix with New Seed, the source input and Upscale….
    private static func replay(_ context: ImageMenuContext) -> [ImageMenuEntry] {
        var entries: [ImageMenuEntry] = []
        if context.canReplay {
            entries += [
                item(
                    .applySettings,
                    String(localized: "Apply Settings", comment: "The Apply Settings command, also its Edit ▸ Undo action name")
                ),
                item(
                    .remix,
                    String(localized: "Remix with New Seed", comment: "Image menus: replays the image's settings with a new seed")
                ),
            ]
        }
        if let source = context.sourceTitle {
            entries.append(item(.useAsSource, source))
        }
        entries.append(item(.upscale, String(localized: "Upscale…", comment: "Image menus: opens the upscale sheet")))
        return entries
    }

    /// Move To ▸, Show in Finder, Remove Prompt and Settings and Move to Trash.
    private static func file(_ context: ImageMenuContext) -> [ImageMenuEntry] {
        [
            moveTo(context), showInFinder(context),
            item(
                .removePromptAndSettings,
                String(localized: "Remove Prompt and Settings", comment: "Undo action name, and the gallery command")
            ),
            moveToTrash(context),
        ]
    }

    private static func log(_ context: ImageMenuContext) -> [ImageMenuEntry] {
        context.hasLog ? [item(.showLog, String(localized: "Show Log", comment: "Image menus: shows the generation log"))] : []
    }

    /// Compare's file commands: Copy Image, Share and Show in Finder.
    private static func compareFile(_ context: ImageMenuContext) -> [ImageMenuEntry] {
        [copyImage(context), share, showInFinder(context)]
    }
}

// MARK: - Entries

nonisolated extension ImageMenuModel {
    private static var none: String {
        String(localized: "None", comment: "Gallery menu: no flag, or no rating")
    }

    private static var viewFullSize: ImageMenuEntry {
        item(.viewFullSize, String(localized: "View Full Size", comment: "Opens the full-size viewer: menu item and VoiceOver action"))
    }

    private static var share: ImageMenuEntry {
        item(.share, String(localized: "Share", comment: "Menu item that shares the selected images"), systemImage: "square.and.arrow.up")
    }

    private static var export: ImageMenuEntry {
        item(.export, String(localized: "Export…", comment: "Image menus: saves copies of the images elsewhere"))
    }

    private static var compare: ImageMenuEntry {
        item(.compare, String(localized: "Compare", comment: "Opens Compare on an image: menu item and VoiceOver action"))
    }

    private static var adjustBoxes: ImageMenuEntry {
        item(.adjustBoxes, String(localized: "Adjust Boxes…", comment: "Image menus: edits an Ideogram image's boxes over it"))
    }

    private static var makeSelect: ImageMenuEntry {
        item(.makeSelect, String(localized: "Make Select", comment: "Compare: the candidate becomes the select"))
    }

    private static func close(compare: Bool) -> ImageMenuEntry {
        item(
            .close,
            compare
                ? String(localized: "Close Compare", comment: "Compare's menu: closes Compare")
                : String(localized: "Close", comment: "Closes what it is on: a sheet, the viewer, or the viewer's menu")
        )
    }

    private static func copyImage(_ context: ImageMenuContext) -> ImageMenuEntry {
        let title = context.count > 1
            ? String(localized: "Copy \(context.count) Images", comment: "Image menus: copies the selected images")
            : String(localized: "Copy Image", comment: "Image menus: copies the image")
        return item(.copyImage, title, systemImage: Symbol.copy)
    }

    /// The image's prompt and seed, when it has them, and its path.
    private static func copyInfo(_ context: ImageMenuContext) -> ImageMenuEntry {
        var children: [ImageMenuEntry] = []
        if context.hasPrompt {
            children.append(item(.copyPrompt, String(localized: "Prompt", comment: "Copy Info submenu: copies the prompt")))
        }
        if context.hasSeed {
            children.append(item(.copySeed, String(localized: "Seed", comment: "Copy Info submenu: copies the seed")))
        }
        children += [
            item(.copyRelativePath, String(localized: "Relative Path", comment: "Copy Info submenu: the path inside the output folder")),
            item(.copyAbsolutePath, String(localized: "Absolute Path", comment: "Copy Info submenu: the full path")),
        ]
        return submenu(
            "copyInfo",
            String(localized: "Copy Info", comment: "Image menus: the submenu that copies a prompt, seed or path"),
            children
        )
    }

    private static func showInFinder(_ context: ImageMenuContext) -> ImageMenuEntry {
        let title = context.count > 1
            ? String(localized: "Show \(context.count) in Finder", comment: "Gallery context menu, several images")
            : String(localized: "Show in Finder", comment: "Gallery context menu: shows the image in a Finder window")
        return item(.showInFinder, title)
    }

    private static func moveToTrash(_ context: ImageMenuContext) -> ImageMenuEntry {
        let title = context.count > 1
            ? String(localized: "Move \(context.count) Images to Trash", comment: "Gallery context menu, several images")
            : String(localized: "Move to Trash", comment: "Moves images to the Trash: menu item and undo action name")
        return item(.moveToTrash, title, systemImage: Symbol.delete)
    }

    /// Default, the other folders and New Folder…. A folder is left out only when
    /// every image the move takes is already in it; Default always stays.
    private static func moveTo(_ context: ImageMenuContext) -> ImageMenuEntry {
        let others = context.boards.filter { $0 != defaultBoard && context.movingBoards != [$0] }
        var children = [item(.moveTo(defaultBoard), defaultBoard), separator(1)]
        if !others.isEmpty {
            children += others.map { item(.moveTo($0), $0) } + [separator(2)]
        }
        children.append(item(
            .newFolder,
            String(localized: "New Folder…", comment: "Makes a folder; from a menu on images, they move into it")
        ))
        // A submenu, so no ellipsis: choosing a folder moves at once.
        return submenu("moveTo", String(localized: "Move To", comment: "Image menus: the folders to move images to"), children)
    }

    // MARK: Builders

    private static func item(_ action: ImageMenuAction, _ title: String, systemImage: String? = nil) -> ImageMenuEntry {
        ImageMenuEntry(action: action, title: title, systemImage: systemImage, children: [], isChecked: nil, id: "\(action)")
    }

    private static func choice(_ action: ImageMenuAction, _ title: String, checked: Bool) -> ImageMenuEntry {
        ImageMenuEntry(action: action, title: title, systemImage: nil, children: [], isChecked: checked, id: "\(action)")
    }

    private static func submenu(_ id: String, _ title: String, _ children: [ImageMenuEntry]) -> ImageMenuEntry {
        ImageMenuEntry(action: nil, title: title, systemImage: nil, children: children, isChecked: nil, id: id)
    }

    private static func separator(_ index: Int) -> ImageMenuEntry {
        ImageMenuEntry(action: nil, title: "", systemImage: nil, children: [], isChecked: nil, id: "separator.\(index)")
    }
}
