# B12b Content In Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the seven B12b findings (HIG-W6-10, -11, -15, -16, -19, -22, -23): image drops and wells that accept and refuse correctly, standard search fields, a named gallery scope, a resizable and sortable gallery grid, configured open panels and keyboard-usable picker lists.

**Architecture:** One source of truth for "what is a source image" (`SourceImageFormat`), used by the drop target, the paste path and the open panels. The drop target validates against the drag pasteboard before it highlights. New behaviour that can be pure (sorting, size steps, grid diffs, list placement, drop acceptance) lives in small `nonisolated` helpers with Swift Testing coverage. The views only call into them.

**Tech Stack:** SwiftUI + AppKit (macOS 26), Swift 6, Swift Testing, ImageIO, UniformTypeIdentifiers.

**Spec:** `docs/audits/2026-12-hig-audit.md` rows HIG-W6-10, -11, -15, -16, -19, -22, -23 (lines ~583–596), plus the decisions below.

## Decisions taken (2026-12-13)

- **Search scope (W6-16):** name the scope only: the header reads "<Family> Gallery" and the placeholder reads "Search <Family> images". No All Models scope.
- **Grid size (W6-19):** View ▸ Larger Thumbnails (⌘+), Smaller Thumbnails (⌘−) and Default Size (⌘0), plus trackpad pinch. Persisted. No slider.
- **LoRA library (W6-23):** keep the card rows, but in a `List` with selection, the Delete key, Return or double-click to edit, a context menu per row, and a Sort menu (Added, Name, Rating). No `Table`.
- **Picker lists (W6-23):** a single click on a row still chooses it, as now (popover pickers act like menus). ↑/↓ move a selection, Return chooses it, and each row gets a context menu. ↓ in the search field moves into the list.
- **Search field (W6-15):** one `SearchField` (`NSViewRepresentable` over `NSSearchField`) in the gallery, the LoRA picker and Prompt History. Only the gallery keeps recent searches.
- **Queue (W6-23's last clause):** no change. The 360×500 sheet is gone: the queue has been the trailing inspector since B9, and `.listStyle(.sidebar)` with a hidden background is deliberate there (`QueueDrawerView.swift:130`). Say so in the audit.
- **HEIC, HEIF, TIFF, GIF, BMP:** accepted everywhere a source image is, and converted to a temporary PNG before adoption (the same as paste). PNG, JPEG and WebP go through untouched.

## Global Constraints

- Swift 6, default actor isolation `MainActor`: every pure helper here is `nonisolated` on the type and on each extension (AGENTS.md "Swift concurrency").
- Tests are Swift Testing, pure logic only, no UI tests.
- Every new or reworded user-facing string goes in `Resources/Localizable.xcstrings` (one literal; counts as plural variants). Run `scripts/sync-strings.sh` after a command-line build.
- Icon-only controls use `.buttonStyle(.iconButton)` / `.iconButtonCompact` and `.iconLabel(_:help:)`. A `Menu` uses `.iconMenuLabel()` + `.menuStyle(.borderlessButton)`. The filter bar is a 22pt row.
- Open panels go through `presentForWindow()`, never `runModal()`.
- Every source-image entry point passes its path through `settings.adoptSourceImage(_:)`.
- Before every commit, run both, and both must pass: `swiftformat --lint --config .swiftformat .` and `swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict`.
- Work on a new branch `hig-b12b-content-in` from `main`. Finish with a PR, never a local merge. No AI attribution anywhere.

Test command for one suite (replace the suite name):

```bash
xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" test \
  -only-testing:"MLXBits Image StudioTests/<SuiteName>" 2>&1 | tail -20
```

## Review Focus

1. **The list is full and the user drags a row to reorder it:** the reorder still works, because a drag from inside the app is accepted when the list is full. Tested in Task 2 (`fullListAcceptsInternalDrag`) and Task 3 (`placeMovesExistingEvenWhenFull`).
2. **A Finder drag that mixes images and other files:** the target highlights, the images are added, and the rest are skipped without an error. Tested in Task 2 (`mixedFileURLsAccepted`).
3. **A pasted or dropped HEIC goes through the sandboxed (App Store) build:** the temp PNG is adopted, not the original HEIC. Covered by the order in Task 1 Step 5: convert, then `adoptSourceImage`. Hand check in the App Store scheme.
4. **Sort by rating with many unrated images:** the order is stable (newest first within a rating), so range selection and ←/→ don't jump around. Tested in Task 6 (`ratingTiesBreakNewestFirst`).
5. **A new image arrives while a filter hides it:** no batch update fires for an item that isn't in the grid. The diff runs on the displayed sections only. Tested in Task 7 (`unchangedSectionsGiveEmptyDiff`).

---

### Task 1: One source-image format, and configured open panels (HIG-W6-22, HIG-W6-10's formats)

**Files:**
- Create: `Utilities/SourceImageFormat.swift`, `Views/Shared/SourceImagePanel.swift`
- Modify: `Views/Shared/GrantingPanel.swift`, `Views/Shared/Img2ImgInputView.swift`, `Views/Shared/EditImageListView.swift`, `Views/ParamsPanel/PromptTemplatePickerView.swift:454-467`, `Views/ParamsPanel/ParamsPanelView.swift:31`, `Utilities/ImagePasteboard.swift`, `Views/Settings/PythonSettingsSection.swift:142`, the `GrantingPanel.chooseFile` callers (`LoraManagerView.swift:234,249`, `LoraLibraryEditorView.swift:158,268`)
- Test: `Tests/SourceImageFormatTests.swift`

**Interfaces:**
- Produces:
  - `nonisolated enum SourceImageFormat`
    - `static let nativeExtensions: Set<String>`: `["png", "jpg", "jpeg", "webp"]`, which mflux reads as they are.
    - `static let contentTypes: [UTType]`: `[.png, .jpeg, .webP, .heic, .heif, .tiff, .gif, .bmp]`.
    - `static func isAcceptable(_ url: URL) -> Bool`: the extension's `UTType` conforms to one of `contentTypes`.
    - `static func usablePath(for path: String, tempPrefix: String) throws -> String?`: a native file returns its own path. Another acceptable image returns a new PNG in `FileManager.default.temporaryDirectory`, named as `ImagePasteboard` names pasted images. A non-image returns nil. Throws when the PNG can't be written.
  - `enum SourceImagePanel { static func choose(message: String, prompt: String, allowsMultiple: Bool, library: String) async -> [URL] }`: `allowedContentTypes = SourceImageFormat.contentTypes`, `allowsOtherFileTypes = false`, and `startInLibrary(library)`.
  - `GrantingPanel.chooseFile(title:message:startingAt:allowedContentTypes:access:)`, where `allowedContentTypes: [UTType]` is a new parameter and `allowsOtherFileTypes` is false.
  - `extension UTType { static let safetensors: UTType }` = `UTType(filenameExtension: "safetensors") ?? .data`, in `GrantingPanel.swift`.

- [ ] **Step 1: Write the failing tests** (`SourceImageFormatTests`)

```swift
@Test func acceptsImageTypesOnly() {
    for name in ["a.png", "a.JPG", "a.webp", "a.heic", "a.tiff", "a.gif"] {
        #expect(SourceImageFormat.isAcceptable(URL(fileURLWithPath: "/tmp/\(name)")))
    }
    for name in ["a.txt", "a.safetensors", "a"] {
        #expect(!SourceImageFormat.isAcceptable(URL(fileURLWithPath: "/tmp/\(name)")))
    }
}
@Test func nativeFormatPassesThrough() throws  // write a 2×2 PNG, expect usablePath == its own path
@Test func tiffConvertsToPNG() throws          // write a 2×2 TIFF with CGImageDestination; result ends in ".png",
                                               // differs from the input, and CGImageSource reads it as public.png
@Test func nonImageGivesNil() throws           // a .txt file → nil
```

- [ ] **Step 2: Run `SourceImageFormatTests`.** Expected: build fails, `SourceImageFormat` not found.
- [ ] **Step 3: Implement `SourceImageFormat`.** Do the conversion with ImageIO (`CGImageSourceCreateWithURL` → `CGImageDestination` as `UTType.png`), not `NSImage`, so it can run off the main actor.
- [ ] **Step 4: Run `SourceImageFormatTests`.** Expected: PASS.
- [ ] **Step 5: Wire it in.**
  - Replace each `["png", "jpg", "jpeg", "webp"]` source-image literal with `SourceImageFormat.nativeExtensions`. Leave `GalleryStore.imageExtensions` alone: that set is about gallery files, not source images.
  - The three image pickers (Img2Img, Edit list, template example) use `SourceImagePanel.choose`. Messages: "Choose an image to start from" (prompt "Choose"), "Add reference images for Edit mode" (prompt "Add") and "Choose an image that shows this style" (prompt "Choose").
  - Each chosen URL goes `usablePath(for:tempPrefix:)` → `adoptSourceImage`, in that order.
  - `ImagePasteboard.pastedImagePath` accepts any `isAcceptable` file URL and runs it through `usablePath`.
  - `GrantingPanel.configure`: `panel.message = message ?? title`, so every title-only caller gets a visible purpose in one place. Remove `allowsOtherFileTypes = true`. LoRA callers pass `[.safetensors]`.
  - `PythonSettingsSection.swift:142`: move its `title` into `message` by hand.
- [ ] **Step 6: Run both lint commands and the full test suite.** Expected: clean, all tests pass.
- [ ] **Step 7: Commit:** `B12b: one source-image format; image and LoRA panels filter and say why (HIG-W6-22)`

### Task 2: Drop target that validates before it highlights (HIG-W6-10)

**Files:**
- Modify: `Views/Shared/ImageDropTarget.swift`, `Views/Shared/Img2ImgInputView.swift`, `Views/Shared/EditImageListView.swift`
- Create: `Utilities/DropAcceptance.swift`
- Test: `Tests/DropAcceptanceTests.swift`

**Interfaces:**
- Consumes: `SourceImageFormat.isAcceptable`, `SourceImageFormat.usablePath`, `OutgoingImages.privatePathType`.
- Produces:
  - `enum DropAcceptance { static func accepts(_ pasteboard: NSPasteboard, acceptsNew: Bool) -> Bool }`. True when the pasteboard holds the app's private drag type (always, even when `acceptsNew` is false). Otherwise, when `acceptsNew` is true, it is true for: at least one file URL that is `isAcceptable`; image data (`.png`, `.tiff`, `public.heic`, `public.jpeg`); or a file promise whose promised type conforms to `.image`. False for everything else.
  - `imageDropTarget(isTargeted: Binding<Bool>, allowsMultiple: Bool = false, acceptsNew: Bool = true, onPaths: @escaping ([String]) -> Void, onFailure: @escaping () -> Void)`. The `extensions:` parameter goes. It uses `onDrop(of:delegate:)` with a private `DropDelegate`: `validateDrop` and `dropEntered` call `DropAcceptance.accepts(NSPasteboard(name: .drag), acceptsNew:)`, and `isTargeted` is set only when that returns true.
  - `ImageDropResolver` also resolves providers that carry image data or a promised file: `loadFileRepresentation(for: .image)`, copied to the temp directory before the callback returns. Every path goes through `usablePath`, off the main actor. When nothing usable comes out, it calls `onFailure`.
  - `AppAlert` factory `ImagePasteboard.dropFailed()`: title "Couldn't Add the Image", message "Drop a PNG, JPEG, WebP, HEIC, TIFF or GIF image."

- [ ] **Step 1: Write the failing tests** (`DropAcceptanceTests`). Each test uses its own `NSPasteboard(name: .init("b12b-\(UUID())"))` and releases it at the end.

```swift
@Test func imageFileURLAccepted()       // file URL to a .png → true
@Test func textFileURLRefused()         // file URL to a .txt → false
@Test func mixedFileURLsAccepted()      // .txt + .heic → true
@Test func imageDataAccepted()          // setData(png, forType: .png) → true
@Test func plainTextRefused()           // setString("hello", forType: .string) → false
@Test func fullListRefusesNewImage()    // .png URL, acceptsNew: false → false
@Test func fullListAcceptsInternalDrag() // private type set, acceptsNew: false → true
```

- [ ] **Step 2: Run `DropAcceptanceTests`.** Expected: build fails, `DropAcceptance` not found.
- [ ] **Step 3: Implement `DropAcceptance` and the delegate-based `imageDropTarget`.** Use `readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])` and filter with `isAcceptable`. Don't use `urlReadingContentsConformToTypes`: it reads the file's metadata, and the drag pasteboard is read on every mouse move.
- [ ] **Step 4: Run `DropAcceptanceTests`.** Expected: PASS.
- [ ] **Step 5: Adopt it in the wells.** Img2Img: `acceptsNew: true`. Edit list: `acceptsNew: !isFull`. Both show `dropFailed()` through their existing `errorAlert`.
- [ ] **Step 6: Run lint and the full test suite.** Expected: clean and green.
- [ ] **Step 7: Commit:** `B12b: drop targets highlight only for images they can take (HIG-W6-10)`

### Task 3: Wells that take focus, copy, paste, delete and reorder by drag (HIG-W6-11, the rest of HIG-W6-10)

**Files:**
- Modify: `Views/Shared/EditImageListView.swift`, `Views/Shared/Img2ImgInputView.swift`
- Test: `Tests/EditImageListAppendTests.swift` (extend it)

**Interfaces:**
- Consumes: `imageDropTarget(…acceptsNew:…)` from Task 2, `OutgoingImages.file(for:removeSettings:)`.
- Produces:
  - `EditImageListView.appendAdopted(_:to:maxCount:adopt:) -> Int` becomes `@discardableResult` and returns how many sources were left out by the cap (duplicates don't count).
  - `static func place(_ sources: [String], at index: Int, in paths: inout [String], maxCount: Int?, adopt: (String) -> String) -> Int`. A source already in `paths` (raw string match, not adopted) moves to `index` and never counts against the cap. A new source is adopted and inserted at `index` while there is room. Returns how many were left out by the cap.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func appendReportsOverflow()             // maxCount 2, paths ["a"], sources ["b","c","d"] → paths ["a","b"], returns 2
@Test func placeMovesExisting()                // ["a","b","c"], place(["c"], at: 0) → ["c","a","b"], returns 0
@Test func placeMovesExistingEvenWhenFull()    // maxCount 3, ["a","b","c"], place(["a"], at: 2) → ["b","a","c"], returns 0
                                               // (insert index counts before removal, like Array.move(fromOffsets:toOffset:))
@Test func placeInsertsNewAtIndex()            // ["a","b"], place(["x"], at: 1), adopt: { "A-" + $0 } → ["a","A-x","b"]
@Test func placeStopsAtCap()                   // maxCount 3, ["a","b"], place(["x","y"], at: 0) → ["A-x","a","b"], returns 1
```

- [ ] **Step 2: Run `EditImageListAppendTests`.** Expected: FAIL (`place` missing; the return value is unused).
- [ ] **Step 3: Implement `place` and the `appendAdopted` return value.**
- [ ] **Step 4: Run `EditImageListAppendTests`.** Expected: PASS.
- [ ] **Step 5: Wire it into the views.**
  - Each thumbnail (Edit row and Img2Img) gets `.focusable()` with a visible focus ring, and `.accessibilityLabel` "Image N: <file name>" (Img2Img: "Input image: <file name>").
  - `.onCopyCommand`: `[NSItemProvider(contentsOf: OutgoingImages.file(for: path, removeSettings: settings.removeSettingsWhenSharing))]`.
  - `.onDeleteCommand`: removes it (Img2Img: `imagePath = ""`).
  - `.onPasteCommand(of: [.fileURL, .image])`: the same as the paste button (Img2Img replaces, the Edit list appends).
  - Each Edit row gets `imageDropTarget(allowsMultiple: true, acceptsNew: !isFull)` that calls `place(_, at: index, …)`. The container target keeps appending. The ▲/▼ buttons stay: they are the keyboard and VoiceOver path. Delete the "drag handle did nothing" comment and say why the buttons stay.
  - When the list is full, a `.caption2` secondary line "Maximum \(maxCount) images" shows where the add buttons were. When a drop, paste or browse leaves images out, the same line reads "Added \(added) of \(offered): maximum \(maxCount) images" until the list next changes. Both strings get plural variants.
- [ ] **Step 6: Run lint and the full test suite.** Expected: clean and green.
- [ ] **Step 7: Commit:** `B12b: reference wells take focus, copy, paste, delete and reorder by drag (HIG-W6-11)`

### Task 4: One search field (HIG-W6-15)

**Files:**
- Create: `Views/Shared/SearchField.swift`
- Modify: `Views/Gallery/GenerationGalleryView.swift:362-379`, `Views/ParamsPanel/LoraManagerView.swift:325`, `Views/ParamsPanel/PromptHistoryPickerView.swift:72-75`

**Interfaces:**
- Produces: `struct SearchField: NSViewRepresentable` with `init(_ placeholder: String, text: Binding<String>, isFocused: Binding<Bool> = .constant(false), recentsAutosaveName: String? = nil, controlSize: NSControl.ControlSize = .small, onSubmit: (() -> Void)? = nil, onMoveDown: (() -> Void)? = nil)`.
  - `text` updates live (`controlTextDidChange`).
  - Setting `isFocused` to true makes the field first responder. It goes back to false when editing ends, which is what the gallery's ⌘F (`searchFocused`) drives.
  - Return calls `onSubmit`, and ↓ calls `onMoveDown` (`control(_:textView:doCommandBy:)`, `insertNewline:` / `moveDown:`).
  - When `recentsAutosaveName` is set, the field gets the standard recents `searchMenuTemplate` (recents title, items, separator, Clear Recent Searches). Return records the search.
  - Esc clears the text. That is `NSSearchField`'s own behaviour; keep it.

- [ ] **Step 1: Implement `SearchField`.** It is a view, so there is no unit test; the hand checks in Task 9 cover it.
- [ ] **Step 2: Swap it in.**
  - Gallery: replace the magnifier, the `TextField` and the clear button with `SearchField(placeholder, text: $searchText, isFocused: $searchFocusedFlag, recentsAutosaveName: "GallerySearch")`. Turn the `@FocusState searchFocused` into a `Bool` that ⌘F sets.
  - LoRA picker and Prompt History: same field, no recents, with the placeholders they have now.
- [ ] **Step 3: Build, lint and test.** Expected: clean and green. Check that ⌘F still focuses the gallery search.
- [ ] **Step 4: Commit:** `B12b: one native search field in the gallery and the pickers (HIG-W6-15)`

### Task 5: Name the gallery's scope (HIG-W6-16)

**Files:**
- Modify: `Views/Gallery/GenerationGalleryView.swift:347` (header) and the search placeholder from Task 4

- [ ] **Step 1:** The header becomes `Text("\(modelFilter.displayName) Gallery")`, and the placeholder `String(localized: "Search \(modelFilter.displayName) images")`. Both go in the catalog.
- [ ] **Step 2: Build and lint.** Then commit: `B12b: the gallery says which model it shows and searches (HIG-W6-16)`

### Task 6: Sort order (HIG-W6-19, sorting)

**Files:**
- Modify: `Utilities/GallerySearch.swift`, `Views/Gallery/GenerationGalleryView.swift` (the filter at :72 and the filter bar)
- Test: `Tests/GallerySearchTests.swift` (extend it)

**Interfaces:**
- Produces:
  - `nonisolated enum GallerySort: String, CaseIterable, Sendable { case newest, oldest, rating, name }`.
  - `GallerySearch.sorted(_ items: [GalleryItem], by: GallerySort) -> [GalleryItem]`.
    - `newest` / `oldest` sort by `modifiedAt`.
    - `rating` sorts highest first; ties break newest first.
    - `name` sorts by file name with `.localizedStandard`; ties break newest first.

- [ ] **Step 1: Write the failing tests:** `newestFirst`, `oldestFirst`, `ratingTiesBreakNewestFirst` (three items, two rated 3 at different dates, one rated 5 → [5, newer 3, older 3]), `nameUsesLocalizedStandard` ("img2" before "img10"), and `sectionsKeepInputOrder` (`GallerySearch.sections` keeps the sorted order inside a board).
- [ ] **Step 2: Run `GallerySearchTests`.** Expected: FAIL.
- [ ] **Step 3: Implement it.** Apply `sorted` to the filtered list before `sections`. If `sections` re-sorts, take that out.
- [ ] **Step 4: Run `GallerySearchTests`.** Expected: PASS.
- [ ] **Step 5: Add a Sort menu to the filter bar.**
  - A `Menu` holding a `Picker` with Newest First, Oldest First, Highest Rated and Name.
  - Label: `arrow.up.arrow.down`, with `.iconMenuLabel()` and `.menuStyle(.borderlessButton)`, named "Sort".
  - Store the choice in `@AppStorage("gallerySort")`, default `.newest`.
- [ ] **Step 6: Lint, build, test, then commit:** `B12b: sort the gallery by date, rating or name (HIG-W6-19)`

### Task 7: Thumbnail size, and animated inserts and deletes (HIG-W6-19, the rest)

**Files:**
- Create: `Views/Gallery/GalleryGridGeometry.swift` (size steps and the diff)
- Modify: `Views/Gallery/GalleryCollectionView.swift` (:712 `minCell`, `updateNSView` :1199-1207, `GalleryNSCollectionView` for `magnify(with:)`), the View menu commands in `App/` (where the gallery's focused actions are read, next to `ImageCommands.swift`), `Utilities/KeyboardShortcutCatalog.swift`
- Test: `Tests/GalleryGridGeometryTests.swift`

**Interfaces:**
- Produces:
  - `nonisolated enum GalleryThumbnailSize`
    - `static let steps: [Double] = [64, 96, 128, 192, 256]` and `static let standard = 64.0`.
    - `static func larger(than size: Double) -> Double` and `static func smaller(than size: Double) -> Double`. Both snap to the nearest step first, then move one step, and clamp at the ends.
  - `nonisolated enum GalleryGridDiff { static func changes(from old: [(board: String, ids: [UUID])], to new: [(board: String, ids: [UUID])]) -> (deletes: Set<IndexPath>, inserts: Set<IndexPath>)? }`. Nil when the boards differ in count or order, or when the items both lists keep changed their relative order. Then the caller reloads. (Use the real id type of `GalleryItem.id`.)
  - The size is stored in `@AppStorage("galleryThumbnailSize")` and read through to the coordinator, which replaces the literal `minCell = 64.0`.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func largerSteps()                  // 64→96, 192→256, 256→256, 100 (off-step) → 128
@Test func smallerSteps()                 // 96→64, 64→64, 100 → 64
@Test func insertAtFront()                // [("A",[a,b])] → [("A",[n,a,b])] gives inserts {[0,0]}, deletes {}
@Test func deleteInMiddle()               // [a,b,c] → [a,c] gives deletes {[0,1]}
@Test func insertAndDeleteAcrossSections() // two boards, one item removed in A, one added in B
@Test func boardChangeGivesNil()          // board names differ → nil
@Test func reorderGivesNil()              // [a,b] → [b,a] → nil
@Test func unchangedSectionsGiveEmptyDiff() // same input → empty sets, not nil
```

- [ ] **Step 2: Run `GalleryGridGeometryTests`.** Expected: build fails.
- [ ] **Step 3: Implement both helpers.**
- [ ] **Step 4: Run `GalleryGridGeometryTests`.** Expected: PASS.
- [ ] **Step 5: Wire them in.**
  - `updateNSView`: when the structure changed and `GalleryGridDiff.changes` is non-nil, call `performBatchUpdates` with `deleteItems` / `insertItems`. Use `cv.animator()` unless `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` is on. Afterwards, refresh the visible section headers so their counts update.
  - When the diff is nil, `reloadData()` as now. Keep the existing first-responder restore on both paths.
  - When the size changes, invalidate the layout.
  - Pinch: `magnify(with:)` adds up `event.magnification` and steps once each time the total passes ±0.25. Reset the total at the end of the gesture.
  - Menu items Larger Thumbnails ⌘+ (also ⌘=), Smaller Thumbnails ⌘− and Default Size ⌘0 go in the View menu. They are enabled when the gallery is visible. Add the matching `KeyboardShortcutCatalog` entries; if a catalog test pins every menu shortcut, update it.
- [ ] **Step 6: Lint, build, test, then commit:** `B12b: gallery thumbnail size and animated inserts and deletes (HIG-W6-19)`

### Task 8: Keyboard-usable picker lists and the LoRA library (HIG-W6-23)

**Files:**
- Modify: `Views/ParamsPanel/LoraManagerView.swift:333-344`, `Views/ParamsPanel/PromptHistoryPickerView.swift:98-118`, `Views/ParamsPanel/PromptTemplatePickerView.swift:60-95`, `Views/Settings/LoraLibraryEditorView.swift:54-64` (and its stacks list, if it is a stack of rows too)
- Create: `Models/LoraLibrarySort.swift`
- Test: `Tests/LoraLibrarySortTests.swift`

**Interfaces:**
- Consumes: `SearchField(onSubmit:onMoveDown:)` from Task 4.
- Produces: `nonisolated enum LoraLibrarySort: String, CaseIterable, Sendable { case added, name, rating }` and `static func sorted(_ entries: [LibraryLora], by: LoraLibrarySort) -> [LibraryLora]`.
  - `added` keeps the order it is given.
  - `name` sorts by `displayName` with `.localizedStandard`.
  - `rating` sorts highest first; ties keep the order they had (a stable sort).

- [ ] **Step 1: Write the failing tests:** `addedKeepsInsertionOrder`, `nameUsesLocalizedStandard`, `ratingHighestFirstStable`.
- [ ] **Step 2: Run `LoraLibrarySortTests`.** Expected: FAIL. **Step 3: Implement.** **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: The three popover pickers.**
  - Each becomes `List(selection: $selection)` with `.listStyle(.plain)`, keeping its sections.
  - A row stays a full-width `Button` (`.buttonStyle(.plain)`, `contentShape(Rectangle())`), so a click still chooses it.
  - `.contextMenu(forSelectionType:menu:primaryAction:)`: the primary action (Return or double-click) chooses.
  - The menus offer only actions that already exist:
    - LoRA picker: Add, and for a stack, Apply Stack.
    - Prompt History: Use, Pin / Unpin, Remove.
    - Templates: Use, and for a custom template, Edit… and Delete.
  - `.onDeleteCommand` removes, where the list has a remove today (History, custom Templates).
  - The `SearchField`'s `onMoveDown` focuses the list and selects the first row. `onSubmit` chooses the selection, or the first row when nothing is selected.
  - Keep the Templates rule from AGENTS.md: close the popover before you present the edit sheet.
- [ ] **Step 6: The LoRA library editor.**
  - The rows go into `List(selection: $selected)` (`Set<LibraryLora.ID>`), with the same card content.
  - Primary action: Edit (`editing = entry`).
  - Context menu: Edit…, Default (a toggle), Locate… (when access is lost) and Remove…. Remove goes through the existing `deleting` confirm.
  - `.onDeleteCommand` sets `deleting` for a single selection.
  - Add a Sort `Picker` (`.menu` style) next to Add, stored in `@AppStorage("loraLibrarySort")`.
  - If the stacks list is a stack of rows too, give it the same List treatment, without sorting.
- [ ] **Step 7: Lint, build, test, then commit:** `B12b: picker and library lists take the keyboard, a context menu and a sort (HIG-W6-23)`

### Task 9: Strings, audit and hand checks

**Files:** `Resources/Localizable.xcstrings`, `docs/audits/2026-12-hig-audit.md`

- [ ] **Step 1:** Run `scripts/sync-strings.sh`. Add the plural variants for "Maximum %lld images" and "Added %lld of %lld…".
- [ ] **Step 2: Update the audit.**
  - Mark B12b done (PR number to come) in the summary at lines 66–84, the batch table (:288) and the phase table (:165). Update the remaining day count (about 53 − 8.5).
  - Add a one-line note on W6-23's queue clause: no change, for the reasons under Decisions.
- [ ] **Step 3: Build into Xcode's DerivedData**, so the user only has to relaunch. Write the hand-check list for the PR body:
  - **Drops:** a HEIC from Finder; an image from Photos; an image from Safari; a .txt file (no highlight); a drop on a full Edit list (no highlight, and the "Maximum" line shows); reorder by dragging a row onto another row.
  - **Wells:** Tab to a thumbnail, then ⌘C, ⌘V and Delete.
  - **Search:** Esc clears the gallery search; recents show; ⌘F focuses the field.
  - **Grid:** ⌘+ / ⌘− and pinch; each sort order; generate an image and watch it animate in; delete one.
  - **Lists:** ↑/↓ then Return in each picker; right-click a row; the LoRA library sort and the Delete key.
  - **Panels:** open each image panel and the LoRA panel; non-images are greyed out, and each panel's message says what it is for.
  - **App Store scheme:** paste a HEIC.
- [ ] **Step 4: Commit:** `B12b: strings and audit`. Then a fresh-subagent branch review, then a PR with the `pr` skill.
