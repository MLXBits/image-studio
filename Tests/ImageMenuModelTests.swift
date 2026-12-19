@testable import MLXBits_Image_Studio
import Testing

/// The one context-menu model every image surface reads (HIG-W6-05, HIG-W6-06):
/// each surface's entries and their order, as the B12a table sets them.
struct ImageMenuModelTests {
    /// One image with everything a menu can offer.
    private static func full(_ surface: ImageMenuSurface) -> ImageMenuContext {
        ImageMenuContext(
            surface: surface, count: 1,
            hasPrompt: true, hasSeed: true, canReplay: true, hasLog: true, canAdjustBoxes: true,
            sourceTitle: "Use as Source", boards: ["Default", "Cats", "Dogs"], movingBoards: ["Default"]
        )
    }

    private static func titles(_ sections: [[ImageMenuEntry]]) -> [[String]] {
        sections.map { section in section.map(\.title) }
    }

    private static func entry(_ title: String, in sections: [[ImageMenuEntry]]) -> ImageMenuEntry? {
        sections.joined().first { $0.title == title }
    }

    private static func allEntries(_ entries: [ImageMenuEntry]) -> [ImageMenuEntry] {
        entries.flatMap { [$0] + allEntries($0.children) }
    }

    private static func submenus(of surface: ImageMenuSurface) -> [[ImageMenuEntry]] {
        ImageMenuModel.sections(for: full(surface)).joined().map(\.children).filter { !$0.isEmpty }
    }

    @Test func gridMenuHasFourSectionsInOrder() {
        #expect(Self.titles(ImageMenuModel.sections(for: Self.full(.grid))) == [
            ["View Full Size", "Copy Image", "Copy Info", "Share", "Export…"],
            ["Flag", "Rating", "Compare"],
            ["Apply Settings", "Remix with New Seed", "Use as Source", "Upscale…"],
            ["Move To", "Show in Finder", "Remove Prompt and Settings", "Move to Trash"],
        ])
    }

    @Test(arguments: [
        (ImageMenuSurface.grid, [
            ["View Full Size", "Copy Image", "Copy Info", "Share", "Export…"],
            ["Flag", "Rating", "Compare"],
            ["Apply Settings", "Remix with New Seed", "Use as Source", "Upscale…"],
            ["Move To", "Show in Finder", "Remove Prompt and Settings", "Move to Trash"],
        ]),
        (.detail, [
            ["View Full Size", "Copy Image", "Copy Info", "Share", "Export…"],
            ["Flag", "Rating", "Compare"],
            ["Apply Settings", "Remix with New Seed", "Use as Source", "Upscale…", "Adjust Boxes…"],
            ["Move To", "Show in Finder", "Remove Prompt and Settings", "Move to Trash"],
            ["Show Log"],
        ]),
        (.jobPreview, [
            ["Copy Image", "Copy Info", "Share", "Export…"],
            ["Apply Settings", "Remix with New Seed", "Use as Source", "Upscale…"],
            ["Show in Finder"],
            ["Show Log"],
        ]),
        (.viewer, [
            ["Copy Image", "Copy Info", "Share", "Export…"],
            ["Flag", "Rating"],
            ["Show in Finder"],
            ["Close"],
        ]),
        (.compareCandidate, [
            ["Flag", "Rating", "Make Select"],
            ["Copy Image", "Share", "Show in Finder"],
            ["Close Compare"],
        ]),
        (.compareSelect, [
            ["Copy Image", "Share", "Show in Finder"],
            ["Close Compare"],
        ]),
    ])
    func eachSurfaceMatchesItsTable(surface: ImageMenuSurface, expected: [[String]]) {
        #expect(Self.titles(ImageMenuModel.sections(for: Self.full(surface))) == expected)
    }

    @Test func copyInfoHoldsPromptSeedAndBothPaths() {
        let copyInfo = Self.entry("Copy Info", in: ImageMenuModel.sections(for: Self.full(.grid)))
        #expect(copyInfo?.children.map(\.title) == ["Prompt", "Seed", "Relative Path", "Absolute Path"])
        #expect(copyInfo?.children.map(\.action) == [.copyPrompt, .copySeed, .copyRelativePath, .copyAbsolutePath])
    }

    @Test func missingPromptSeedAndReplayAreLeftOut() throws {
        var context = Self.full(.grid)
        context.hasPrompt = false
        context.hasSeed = false
        context.canReplay = false
        context.sourceTitle = nil
        let sections = ImageMenuModel.sections(for: context)

        #expect(Self.entry("Copy Info", in: sections)?.children.map(\.title) == ["Relative Path", "Absolute Path"])
        let titles = Self.titles(sections)
        try #require(titles.count == 4)
        #expect(titles[2] == ["Upscale…"])
    }

    @Test func useAsSourceTakesTheInputsTitle() {
        var context = Self.full(.jobPreview)
        context.sourceTitle = "Use as Edit Image"
        let entry = Self.entry("Use as Edit Image", in: ImageMenuModel.sections(for: context))
        #expect(entry?.action == .useAsSource)
    }

    @Test func aSectionLeftEmptyIsDropped() {
        var context = Self.full(.jobPreview)
        context.hasLog = false
        #expect(Self.titles(ImageMenuModel.sections(for: context)).last == ["Show in Finder"])
    }

    @Test func detailLeavesOutBoxesAndLogItCannotShow() {
        var context = Self.full(.detail)
        context.canAdjustBoxes = false
        context.hasLog = false
        let titles = Self.titles(ImageMenuModel.sections(for: context))
        #expect(titles.count == 4)
        #expect(!titles.joined().contains("Adjust Boxes…"))
    }

    /// Ruling 11: the viewer flags and rates only an image the gallery holds.
    @Test func viewerWithoutAGalleryImageHasNoFlagOrRating() {
        var context = Self.full(.viewer)
        context.canCull = false
        #expect(Self.titles(ImageMenuModel.sections(for: context)) == [
            ["Copy Image", "Copy Info", "Share", "Export…"],
            ["Show in Finder"],
            ["Close"],
        ])
    }

    @Test func countsAppearInTitles() {
        var context = Self.full(.grid)
        context.count = 3
        let titles = Self.titles(ImageMenuModel.sections(for: context)).joined()
        #expect(titles.contains("Copy 3 Images"))
        #expect(titles.contains("Show 3 in Finder"))
        #expect(titles.contains("Move 3 Images to Trash"))
        #expect(!titles.contains("Copy Image"))
    }

    @Test func moveToLeavesOutTheOnlyBoardBeingMoved() {
        var context = Self.full(.grid)
        context.movingBoards = ["Cats"]
        let moveTo = Self.entry("Move To", in: ImageMenuModel.sections(for: context))
        #expect(moveTo?.children.map(\.action) == [.moveTo("Default"), nil, .moveTo("Dogs"), nil, .newFolder])
        #expect(moveTo?.children.last?.title == "New Folder…")
        #expect(moveTo?.children.allSatisfy { $0.action != nil || $0.isSeparator } == true)

        // From several folders, every folder is a destination.
        context.movingBoards = ["Cats", "Dogs"]
        let fromBoth = Self.entry("Move To", in: ImageMenuModel.sections(for: context))
        #expect(fromBoth?.children.map(\.action) == [.moveTo("Default"), nil, .moveTo("Cats"), .moveTo("Dogs"), nil, .newFolder])
    }

    @Test func moveToWithNoOtherFolderHasOneSeparator() {
        var context = Self.full(.grid)
        context.boards = ["Default"]
        let moveTo = Self.entry("Move To", in: ImageMenuModel.sections(for: context))
        #expect(moveTo?.children.map(\.action) == [.moveTo("Default"), nil, .newFolder])
    }

    @Test func flagAndRatingCheckTheCurrentValue() {
        var context = Self.full(.grid)
        context.flag = .reject
        context.rating = 3
        let sections = ImageMenuModel.sections(for: context)
        let flag = Self.entry("Flag", in: sections)?.children ?? []
        #expect(flag.map(\.title) == ["Pick", "Reject", "None"])
        #expect(flag.map(\.isChecked) == [false, true, false])
        let rating = Self.entry("Rating", in: sections)?.children ?? []
        #expect(rating.map(\.action) == [.rating(0), .rating(1), .rating(2), .rating(3), .rating(4), .rating(5)])
        #expect(rating.map(\.isChecked) == [false, false, false, true, false, false])
    }

    @Test(arguments: [
        ImageMenuSurface.grid, .detail, .jobPreview, .viewer, .compareSelect, .compareCandidate,
    ])
    func onlyCopyShareAndTrashHaveSymbols(surface: ImageMenuSurface) {
        var context = Self.full(surface)
        context.count = 2
        let entries = Self.allEntries(Array(ImageMenuModel.sections(for: context).joined()))
        let symbols = entries.filter { $0.systemImage != nil }
        for entry in symbols {
            #expect([ImageMenuAction.copyImage, .share, .moveToTrash].contains(entry.action))
        }
        #expect(Self.entry("Copy 2 Images", in: [entries])?.systemImage == "document.on.document")
        #expect(Self.entry("Share", in: [entries])?.systemImage == "square.and.arrow.up")
        if let trash = entries.first(where: { $0.action == .moveToTrash }) {
            #expect(trash.systemImage == "trash")
        }
    }

    @Test(arguments: [
        ImageMenuSurface.grid, .detail, .jobPreview, .viewer, .compareSelect, .compareCandidate,
    ])
    func entryIDsAreUniqueWithinAMenu(surface: ImageMenuSurface) {
        for list in ImageMenuModel.sections(for: Self.full(surface)) + Self.submenus(of: surface) {
            #expect(Set(list.map(\.id)).count == list.count)
        }
    }
}
