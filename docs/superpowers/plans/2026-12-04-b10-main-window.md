# B10 Main Window and Toolbar Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move the main window's control bar into one Liquid Glass toolbar (PR 1, B10b). Then rebuild the pane row on a system split view with adaptive width and state restoration (PR 2, B10a).

**Architecture:**
- `ContentView.mainToolbar` becomes a customizable `.toolbar(id: "main")` that holds the model button, queue status, pills and Generate.
- `topControlBar` is deleted.
- The Generate control becomes a small view of its own in `Views/Toolbar/`.
- PR 2 swaps the hand-built `HStack` divider for `HSplitView`, plus an AppKit hook that sets holding priorities and restores the saved width.

**Tech Stack:** SwiftUI and AppKit, macOS 26 SDK, Swift 6 (default `@MainActor`), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-04-b10-main-window-design.md`

**Spec adjustments made while planning** (also folded into the spec):
- HIG-W1-02 (params glyph and shortcut) and HIG-W1-17 (window title) move to PR 1. Both live on the toolbar.
- PR 1 starts by moving the model-change observers off `ModelButton`. A toolbar item's view is torn down while the viewer hides the toolbar, and those observers reset the form when the model changes.

## Global Constraints

- Lint gate before every commit:
  - `swiftformat --lint --config .swiftformat .`
  - `swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict`
- Zero compiler warnings. Isolation mistakes are errors.
- Every icon-only control takes `.iconLabel(_:help:)`. Toolbar items are exempt from the 28/22pt size rule, not from labels.
- Every new or reworded string goes in `Resources/Localizable.xcstrings`. Pass literals to SwiftUI. Use `String(localized:comment:)` for `String`s. Run `scripts/sync-strings.sh` after a command-line build.
- Tests are Swift Testing and cover pure logic only. No UI tests.
- Never edit `.xcodeproj`. `Views/Toolbar/` is inside `Views`, which `project.yml` already lists, so run `xcodegen generate` only to pick up the new files. Don't commit scheme diffs.
- Don't quit or relaunch the user's running app. Build with `xcodebuild` and hand the visual checks to the user.
- The gallery stays resizable but can't be hidden. The params pane stays 350pt fixed, with its 305pt row budget.
- The model button keeps its two-line label (user decision).
- Build: `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" -configuration Debug build`
- Tests: `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" test`

## Review Focus

1. **The model changes while the viewer is up.** Examples: Apply Settings from the viewer, or a "Use this model" arriving from the Models window. The form reset and warm-model eviction must still run, because they no longer live on a view that the hidden toolbar tears down. Task 1 pins this. It is hand-checked: there is no UI test.
2. **Generate ▸ Model is enabled with the main window in front.** `.focusedSceneValue(\.modelSwitch, …)` must be published from the window body, not from a toolbar item. Task 1.
3. **Generate is blocked** (library missing, Python missing, a bad folder name). The toolbar Generate is disabled, its tooltip says why, and VoiceOver reads the reason as its hint. Task 3.
4. **The seed flips between random and fixed while the toolbar is customized.** Generate changes from `Menu` to `Button` under the same item `id`, and it keeps its place. The fixed-seed pill appears and disappears without leaving an empty glass blob. Task 4.
5. **Narrow widths.** At about 760pt, Generate may move into the » overflow. The user accepts this. ⌘↩ and Generate ▸ Generate must still work. Nothing may draw over anything else. Task 4's hand check.

---

# PR 1 (B10b): the toolbar

Branch: `hig-b10-toolbar` (exists; the spec is committed on it).

> **As built:** the user's hand checks changed Tasks 3 and 4. Generate is a plain
> prominent `Button` plus a separate batch chevron `Menu`, together in one centred
> (`.principal`) item, because a toolbar `Menu(primaryAction:)` draws as an untinted
> segmented control. Queue is the last trailing (`.primaryAction`) item. The model
> button is a pill like the residency pills. The spec's B10b section has the final
> layout; the steps below are the plan as first written.

### Task 1: Move the model observers and the Model menu off the model button

**Files:**
- Modify: `App/ContentView.swift`. Move the `.onChange` chain and `.focusedSceneValue` now on `headerModelButton` (about `:248-300`) and on `ModelButton.body` into a `ViewModifier` on the window body.
- Modify: `Views/ParamsPanel/ModelButton.swift`. Remove `.focusedSceneValue(\.modelSwitch, switchMenu)` from `body`, and expose the menu content.

**Interfaces:**
- Produces: `ModelButton.switchMenu`, made `internal` (it is `private` today), or an equivalent `ModelSwitchMenu` view built from the same inputs, so ContentView can publish it.
- Produces: `headerModelButton` with no modifiers attached: just the `ModelButton(...)` call.

- [ ] **Step 1: Move each `.onChange(of:)` now chained on `headerModelButton` onto `bodyBase`, unchanged and in the same order.** That is: `gallery.cullRevision`, `currentSelection.key` (initial), `params.customModelRepo` (initial), `params.customBaseModel` (initial), `params.model`, `params.customBaseModel`, and any after those. `bodyBase` is already split for the type-checker. If the chain gets too long, put them in a `private struct ModelObservers: ViewModifier` in `ContentView.swift` and apply it with `.modifier(...)`.
- [ ] **Step 2: Publish the Model menu from the window.** Add `.focusedSceneValue(\.modelSwitch, …)` next to `.focusedSceneValue(\.mainWindow, mainWindowActions)` (about `:719`), and remove it from `ModelButton.body`.
- [ ] **Step 3: Build.** The command is in Global Constraints. Expected: `** BUILD SUCCEEDED **`, with no new warnings.
- [ ] **Step 4: Run the tests.** Expected: all pass. `FamilyFormsTests` and `ModelChangeObserver`'s tests must not change.
- [ ] **Step 5: Lint, then commit.** Message: `refactor: model observers live on the window, not the model button`.

### Task 2: One rule for Generate's title, and the params toggle's shortcut and glyph

**Files:**
- Modify: `App/GenerateCommands.swift`. Add `GenerateTitle` beside `BatchSizes`, and use it in `generateItems`.
- Modify: `App/MainWindowCommands.swift:108`. Change `toggleParams` to ⌥⌘P.
- Modify: `App/ContentView.swift`. The params toggle's glyph becomes `slider.horizontal.3`.
- Test: `Tests/GenerateTitleTests.swift` (new) and `Tests/KeyboardShortcutCatalogTests.swift`.

**Interfaces:**
- Produces: `nonisolated enum GenerateTitle: Equatable { case generate, addToQueue }`, with:
  - `static func current(isAnyRunning: Bool) -> GenerateTitle`;
  - `var title: LocalizedStringKey` ("Generate" / "Add to Queue", the existing catalog keys).

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func idleSaysGenerate() { #expect(GenerateTitle.current(isAnyRunning: false) == .generate) }
@Test func runningSaysAddToQueue() { #expect(GenerateTitle.current(isAnyRunning: true) == .addToQueue) }
// KeyboardShortcutCatalogTests
@Test func parametersToggleIsNotTheSystemSidebarShortcut() {
    #expect(KeyboardShortcutCatalog.toggleParams.key == "p")
    #expect(KeyboardShortcutCatalog.toggleParams.modifiers == [.command, .option])
}
```

Match `Binding`'s real property names when writing the shortcut test.

- [ ] **Step 2: Run them and check they fail.** Expected: a compile failure (`GenerateTitle` is undefined), or the shortcut test fails on `"s"`.
- [ ] **Step 3: Implement.**
  - Add `GenerateTitle`.
  - In `GenerateCommands.generateItems`, use `Button(GenerateTitle.current(isAnyRunning: context.queues.isAnyRunning).title)`.
  - Set `toggleParams = Binding(key: "p", modifiers: [.command, .option])`.
  - Change the toolbar glyph from `sidebar.leading` to `slider.horizontal.3`.
- [ ] **Step 4: Run the tests and check they pass.** Expected: they pass, including the existing `menuShortcutsDoNotCollide`.
- [ ] **Step 5: Lint, then commit.** Message: `feat: params toggle uses ⌥⌘P and its own glyph; one Generate title rule (HIG-W1-02)`.

### Task 3: The toolbar Generate control

**Files:**
- Create: `Views/Toolbar/GenerateToolbarButton.swift`.
- Run `xcodegen generate` so the new folder is picked up. Commit the `.pbxproj` change.

**Interfaces:**
- Consumes: `GenerateTitle` (Task 2) and `BatchSizes.counts` (existing).
- Produces: `struct GenerateToolbarButton: View` with these inputs:
  - `title: GenerateTitle`
  - `isEnabled: Bool`
  - `blockMessage: String?`. It is `nil` when Generate can run; otherwise it is `GenerateBlock.message`.
  - `batchCounts: [Int]?`. It is `nil` when the seed is fixed: no menu then.
  - `shortcutCount: Int`
  - `generate: () -> Void`
  - `generateBatch: (Int) -> Void`

- [ ] **Step 1: Implement.**
  - With `batchCounts != nil`: `Menu { ForEach(counts) { Button("Generate \(count)") … } } label: { Label(title.title, systemImage: "wand.and.stars") } primaryAction: generate`.
  - With `batchCounts == nil`: a `Button` with the same `Label`.
  - Both get:
    - `.labelStyle(.titleAndIcon)`, on the Menu or Button itself. The label is the wrong place, because the toolbar's icon-only style overrides it (see `ProfileMenu`).
    - `.buttonStyle(.glassProminent)` and `.disabled(!isEnabled)`.
    - `.help(blockMessage ?? "Generate (\(KeyboardShortcutCatalog.generate.symbols))")` and `.accessibilityHint(blockMessage ?? "")`.
  - Batch items keep today's titles ("Generate \(count)"). The item whose count is `shortcutCount` shows ⌥⌘↩ through `.keyboardShortcut(KeyboardShortcutCatalog.generateBatch)`.
  - No shortcut glyphs in the label, and no white or accent drawing.
- [ ] **Step 2: Build.** Expected: it succeeds with no warnings. The control isn't wired in yet. That happens in Task 4.
- [ ] **Step 3: Lint, then commit.** Message: `feat: system Generate control for the toolbar (HIG-W3-02)`.

### Task 4: The main toolbar replaces the control bar

**Files:**
- Modify: `App/ContentView.swift`. Rewrite `mainToolbar` (about `:730-790`) and delete `topControlBar` (about `:852-920`), keeping `queueStatusLabel`, `queueProgress` and `fixedSeedPill`. Remove `topControlBar` from the `safeAreaInset` stack; the banners stay there in this PR. Add `.toolbar(removing: .title)`.
- Modify: `Views/ParamsPanel/ModelButton.swift`. Drop the split button's `RoundedRectangle(cornerRadius: 6).fill(.fill.quaternary)` background, so the toolbar's glass draws the capsule. Keep `CappedWidth`, the two-line label, the chevron `Menu`, eject and `HaloModifier`.

**Interfaces:**
- Consumes: `GenerateToolbarButton` (Task 3), `GenerateTitle` (Task 2), `headerModelButton` with no modifiers (Task 1).

- [ ] **Step 1: Rewrite `mainToolbar` as `@ToolbarContentBuilder`, returning `some CustomizableToolbarContent`, applied with `.toolbar(id: "main") { mainToolbar }`.** Items, by `id` and placement, in this order:
  - **Not customizable** (`.customizationBehavior(.disabled)`):
    - `"params"`, `.navigation`: the params toggle.
    - `"model"`, `.navigation`: `headerModelButton`.
    - `"generate"`, `.primaryAction`: `GenerateToolbarButton`, fed from:
      - `GenerateTitle.current(isAnyRunning: queues.isAnyRunning)`;
      - `canGenerate` and `generateBlock?.message`;
      - `forms.active?.seed == -1 ? BatchSizes.counts(preset:custom:) : nil`;
      - `settings.batchShortcutCount`;
      - `generate()` and `generate(count:)`.
  - **Customizable:**
    - `"queue"`, `.principal`: today's queue `Button` with `queueStatusLabel`, help text unchanged.
    - `"seed"`, `.principal`: `fixedSeedPill`.
    - `"residency"`, `.principal`: `ResidencyPills(runsOnComfy:)`.
    - `"update"`, `.primaryAction`, `#if !DEBUG`, only when `updates.isUpdateAvailable`:
      `Label("Update Available", systemImage: "arrow.down")` with `.badge(1)`, and no `foregroundStyle`. Keep today's help text.
    - `"notepad"`, `.primaryAction`: unchanged.
    - `ToolbarSpacer(.fixed, placement: .primaryAction)`.
    - `"profile"`, `.primaryAction`: `ProfileMenu`.
    - `ToolbarSpacer(.fixed, placement: .primaryAction)`, then `"generate"` (above).
  - **Deleted:** the `"gear"` Settings item and the `"heart"` Support item.
  - If the builder won't take `if`/`#if` around a customizable item, put the condition inside the item's content instead. Then check at runtime that a hidden item leaves no empty capsule.
- [ ] **Step 2: Delete `topControlBar`, its `ZStack` and its `.bar` background.** Delete `BatchMenuButton`'s use here only. Scenario (`ScenarioBatchQueue.swift`) still uses the type, so it stays.
- [ ] **Step 3: Build, run the tests, run `scripts/sync-strings.sh`, and lint.** Expected: everything is green. "Update Available" is the only new string; the removed ones go stale in the catalog as Xcode decides.
- [ ] **Step 4: Ask the user to hand-check, and wait for the result.** Give these as numbered steps, with key names rather than glyphs:
  1. One glass toolbar, with no strip under it.
  2. The model button's second line shows, and its halo pulses while loading and glows when warm.
  3. Generate shows its pressed and disabled states, and its tooltip gives the reason when blocked.
  4. Generate ▸ Model is enabled.
  5. With the viewer open, Apply Settings to a different model, then close it: the form resets to that model's defaults.
  6. View ▸ Customize Toolbar… shows a palette.
  7. Narrow the window: items overflow into », and nothing overlaps.
  8. Turn on Increase Contrast.
- [ ] **Step 5: Commit.** Message: `feat: the control bar moves into the Liquid Glass toolbar (HIG-W3-01, W3-04–07, W1-17, W1-19)`.

### Task 5: Banners and the single prominent button

**Files:**
- Modify: `Views/Shared/ToolchainBanner.swift`, `Views/Profiles/MissingLibraryBanner.swift`, `Views/Support/SupportNudgeBanner.swift`, and `App/AppSaveFailures.swift` (`SaveFailureBanner`).
- Modify: `Views/Shared/JobPreviewViews.swift:63-66` (the preview Stop).
- Create, if the four banners would otherwise repeat the same chrome (jscpd): `Views/Shared/BannerRow.swift`, a `ViewModifier` named `bannerRow()`.

**Interfaces:**
- Produces: `extension View { func bannerRow() -> some View }`. It replaces each banner's `.padding(16/6)` + `.frame(maxWidth:)` + `.background(.bar)` + bottom `Divider()` with an inline row:
  - `RoundedRectangle(cornerRadius: 8).fill(.fill.quaternary)`;
  - inner padding 12/6;
  - outer padding 10 horizontal, 6 top;
  - no `Divider`.

- [ ] **Step 1: Restyle the banners.** Apply `bannerRow()` to all four. Change every `.controlSize(.mini)` to `.small`. Make "Leave a Tip…" `.bordered`.
- [ ] **Step 2: Restyle the preview Stop.** Make it `Button(role: .destructive)`, `.buttonStyle(.bordered)`, keeping `.controlSize(.small)`. Remove `.tint(.red)`; the role gives the red text.
- [ ] **Step 3: Build, run the tests and lint.** Expected: green, and jscpd shows no rise in duplication.
- [ ] **Step 4: Commit.** Message: `fix: banners are inline rows with small buttons; one prominent button per window (HIG-W3-10, HIG-W3-12)`.

### Task 6: Audit bookkeeping

**Files:**
- Modify: `docs/audits/2026-12-hig-audit.md`.

- [ ] **Step 1: Mark the rows this PR fixes.** Use the "**Fixed in #NNN.**" pattern (fill in once the PR exists), and update the Status section, the batch table's B10 row and the B10 decision row. The rows are:
  - HIG-W1-02, HIG-W1-17, HIG-W1-19;
  - HIG-W3-01, -02, -04, -05, -06, -07, -10, -12.

  Note that HIG-W3-02's model button keeps its custom split on purpose (two-line label). Note the Generate site of HIG-W8-01 as fixed, with the rest of HIG-W8-01 still in B14.
- [ ] **Step 2: Commit.** Message: `docs: B10b rows fixed in the HIG audit`.

Then a fresh-subagent review of the whole branch, then the PR (use the `pr` skill).

---

# PR 2 (B10a): structure (outline; planned in detail after PR 1 merges)

Branch: `hig-b10-structure`, from `main` once PR 1 has merged.

1. **Pane-row arithmetic (pure, TDD).**
   - Add `nonisolated enum PaneLayout` with these constants: params 350, divider 1, preview minimum 320, gallery 160–500.
   - Functions:
     - `minRowWidth(paramsVisible:) -> CGFloat`: about 832 with params, about 481 without.
     - `paramsFit(contentWidth:) -> Bool`: measured without the queue inspector.
     - `growthNeeded(currentWidth:screenWidth:inspectorWidth:) -> CGFloat`.
   - Tests pin each threshold.
2. **The split.**
   - The row becomes `paramsColumn` + `Divider` + `HSplitView { preview, gallery }`.
   - An `NSViewRepresentable` hook in `Views/Shared/SplitViewHook.swift` finds the enclosing `NSSplitView` and its `NSSplitViewController`. It sets the gallery's holding priority to 260 and the preview's to 250, and restores `savedGalleryWidth` once: `setPosition(bounds.width - savedGalleryWidth - dividerThickness, ofDividerAt: 0)`, since `setPosition` takes the divider's position.
   - It saves the width on `didResizeSubviewsNotification` only for a user move, by mouse or VoiceOver: it skips changes while the window is in live resize, while it sets the position itself, and while the inspector or params toggle. `NSSplitViewDividerIndex` alone isn't enough: since macOS 12 layout passes carry it too.
   - If it finds nothing, it does nothing.
   - Delete `DragGesture`, `NSCursor`, `galleryDragBase`, `clampedGalleryWidth` and `galleryWidthStep`.
   - Closes HIG-W1-01 and HIG-W7-10.
3. **Banners above the split.** Move the `safeAreaInset` stack into a `VStack` above the pane row. The spike showed `HSplitView` panes ignore the inset. Keep the inspector outside the stack.
4. **Adaptive width.**
   - The window minimum becomes `PaneLayout.minRowWidth(paramsVisible: false)`, replacing the 900pt constant.
   - Params is visible when `showingParams && paramsFit`.
   - Opening the queue grows the window by the inspector's width. If the screen is full, the inspector narrows to its minimum and params stay.
   - Show Parameters on a too-narrow window widens the window, clamped to the screen.
   - Closes HIG-W1-05, and the collapse part of HIG-W1-04 (reclass that row as Intentional).
5. **Restoration.**
   - `showingParams` becomes `@SceneStorage`.
   - The Settings tab becomes `@AppStorage`.
   - `ModelManagerRouter.selection` is persisted (test its encoding).
   - The previewed gallery path is stored per profile (an `@AppStorage` key carrying the profile ID) and reselected through `pendingSelectPath` at launch and after a profile switch.
   - Closes HIG-W1-06.
6. **Default size.** `.defaultSize(width: 1400, height: 900)` and `.defaultPosition(.center)`. Closes HIG-W1-07.
7. **Bookkeeping.** Audit rows and the user's width hand-checks: W1-R3 to R7.
