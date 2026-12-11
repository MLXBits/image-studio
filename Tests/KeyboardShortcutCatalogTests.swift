@testable import MLXBits_Image_Studio
import SwiftUI
import Testing

/// Help ▸ Keyboard Shortcuts (#37): the list the window shows.
struct KeyboardShortcutCatalogTests {
    private typealias Catalog = KeyboardShortcutCatalog

    @Test func keycapsUseApplesModifierOrder() {
        #expect(Catalog.Binding(key: .return, modifiers: [.command, .option]).keycaps == ["⌥", "⌘", "↵"])
        #expect(Catalog.Binding(key: "k", modifiers: .command).symbols == "⌘K")
        #expect(Catalog.Binding(key: .delete, modifiers: [.command, .shift, .control]).symbols == "⌃⇧⌘⌫")
    }

    /// The SwiftUI buttons bind these, so the list shows what they answer to.
    @Test func boundShortcutsAreListed() {
        let listed = Set(Catalog.sections.flatMap(\.entries).flatMap(\.keys))
        let bindings: [Catalog.Binding] = [
            Catalog.showShortcuts, Catalog.generate, Catalog.generateBatch, Catalog.toggleQueue,
            Catalog.pasteImage, Catalog.deleteRejected, Catalog.addBox, Catalog.stopAll, Catalog.toggleParams,
            Catalog.showNotepad, Catalog.revealInFinder, Catalog.copyPrompt, Catalog.showHelp,
            Catalog.viewFullSize, Catalog.findInGallery, Catalog.zoomIn, Catalog.zoomOut, Catalog.actualSize,
            Catalog.zoomToFit, Catalog.showModels, Catalog.newGroup, Catalog.chooseInputImage,
            Catalog.showScenarioGenerator, Catalog.toggleSidebar, Catalog.export,
        ]
        for binding in bindings {
            #expect(listed.contains(binding.keycaps), "\(binding.symbols) is bound but not listed")
        }
    }

    /// macOS calls it Show in Finder; the list says the same.
    @Test func finderEntryUsesTheStandardName() {
        let actions = Catalog.imageMenu.entries.map(\.action)
        #expect(actions.contains("Show in Finder"))
        #expect(!actions.contains("Reveal in Finder"))
    }

    @Test func sectionsAreNonEmptyAndUnambiguous() {
        #expect(Set(Catalog.sections.map(\.title)).count == Catalog.sections.count)
        for section in Catalog.sections {
            #expect(!section.entries.isEmpty, "\(section.title) is empty")
            let actions = section.entries.map(\.action)
            #expect(Set(actions).count == actions.count, "\(section.title) lists an action twice")
            // One key doing two things in the same place is a listing mistake.
            let keys = section.entries.flatMap(\.keys)
            #expect(Set(keys).count == keys.count, "\(section.title) lists a key twice")
        }
    }

    /// Menu commands answer anywhere in the main window, so no two of them may share a key.
    @Test func menuShortcutsDoNotCollide() {
        let menuSections = [Catalog.general, Catalog.generating, Catalog.windowLayout, Catalog.imageMenu]
        let keys = menuSections.flatMap(\.entries).flatMap(\.keys)
        #expect(Set(keys).count == keys.count)
    }

    /// ⌃⌘S is the system's Show Sidebar, and the parameters pane isn't a sidebar (HIG-W1-02).
    @Test func parametersToggleIsNotTheSystemSidebarShortcut() {
        #expect(Catalog.toggleParams.keycaps == ["⌥", "⌘", "P"])
    }

    /// The Models window has a real sidebar, so it keeps the system's key.
    @Test func modelsSidebarKeepsTheSystemShortcut() {
        #expect(Catalog.toggleSidebar.keycaps == ["⌃", "⌘", "S"])
    }

    @Test func anEmptySearchShowsEverything() {
        #expect(Catalog.filtered("  ").map(\.title) == Catalog.sections.map(\.title))
    }

    @Test func searchMatchesActionsAcrossSections() {
        let found = Catalog.filtered("reject")
        #expect(found.map(\.title) == ["Gallery", "Full-Size View", "Compare View"])
        #expect(found.allSatisfy { section in
            section.entries.allSatisfy { $0.action.localizedCaseInsensitiveContains("reject") }
        })
    }

    @Test func searchMatchingASectionTitleKeepsTheWholeSection() {
        let found = Catalog.filtered("compare view")
        #expect(found.map(\.title) == ["Compare View"])
        #expect(found.first?.entries.count == Catalog.compareView.entries.count)
    }

    @Test func searchMatchesKeycaps() {
        let found = Catalog.filtered("⌥⌘↵")
        #expect(found.flatMap(\.entries).map(\.action) == ["Generate a batch (size set in Settings ▸ Generation)"])
    }

    @Test func aSearchWithNoMatchShowsNothing() {
        #expect(Catalog.filtered("zzzz").isEmpty)
    }

    /// A double-click opens the viewer, so one closes it, and Compare too.
    @Test func doubleClickClosesBothOverlays() {
        let close = { (section: Catalog.Section) in section.entries.first { $0.action == "Close" } }
        #expect(close(Catalog.fullSizeView)?.keys.contains([Catalog.doubleClickGesture]) == true)
        #expect(close(Catalog.compareView)?.keys.contains([Catalog.doubleClickGesture]) == true)
    }
}
