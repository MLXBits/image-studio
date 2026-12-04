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


# PR 2 (B10a): structure

Branch: `hig-b10-structure`, from `main` after #163.

**Goal:** the pane row becomes a system split view that remembers the gallery's
width. The window narrows to 700pt, a half-screen tile, hiding the parameters on the way. It
opens centred at 1400×900 and restores its panes, the Settings tab, the Models
window's entry and the previewed image.

**Spec adjustments made while planning** (also folded into the spec):
- **The tight-screen yield (user decision, 2026-12-04).** The queue never hides
  params. On a screen too narrow for params, preview, gallery and queue at their
  minimums, the preview's 320pt minimum gives way first, down to a floor of 160pt.
- **One rule for saving the gallery width** (superseded by the spike, see "As
  built" below). Save only when the split view's own width is unchanged since the
  last resize and the hook isn't setting the position itself.
- **Show Parameters is disabled when the screen can't fit params**, in the menu
  bar and on the toolbar, rather than doing nothing (HIG: a command that can't
  work is disabled).
- **The previewed path lives in `UserDefaults` directly**, under a key with the
  profile's ID in it. `@AppStorage` can't take a key that is computed per
  instance, and it is the same store.

> **As built:** Task 1's spike changed Tasks 3 and 4.
> - The save rule above fails: a window resize, a params toggle, the queue's
>   animation and a minimum change all post same-width notifications. The hook
>   saves on a mouse-down on the divider (committed once the button is up), and,
>   while VoiceOver or Switch Control runs, on a notification outside any layout.
>   `SplitWidth.isUserMove` became `isAssistiveMove(assistiveTechRunning:previousSplitWidth:splitWidth:layoutUnderWay:)`.
> - Holding priorities and the pane limits go on the `NSSplitViewController`'s
>   items: `setHoldingPriority(_:forSubviewAt:)` throws on a managed split view.
> - Opening the queue at the screen's right edge grows the window off screen, so
>   `MainWindowFrame.keepOnScreenOnceSettled()` shifts it back
>   (`PaneLayout.frameOnScreen`).
> - At 700pt the idle and running toolbars fit; a fixed seed or the residency
>   pills overflow the trailing items into » below 740pt. The minimum stays 700.
>
> The ledger's PR 2 rulings have the details.

## PR 2 Global Constraints

Everything in PR 1's Global Constraints, plus:
- The pane constants are the spec's: params 350 + divider 1, preview minimum 320,
  gallery 160–500, queue inspector minimum 300. Window minimum 700
  (user decision: a half-screen tile on any current MacBook, with room for the
  toolbar; the app is for a full screen or a second display, not a side view),
  params threshold ≈ 832.
- The split hook touches AppKit on the main actor only. If it can't find its
  split view, it does nothing and `HSplitView` behaves as plain SwiftUI.
- The user's running app is never quit. Probe apps for the spike are throwaway
  builds in the scratchpad.

## PR 2 Review Focus

1. **The saved gallery width survives layout.** Narrowing the window until the
   gallery shrinks, toggling params or opening the queue must not overwrite the
   width the user dragged to. A VoiceOver divider adjustment must be saved.
   Task 3 pins the predicate; W1-R7 is the hand check.
2. **A 1024pt-wide screen with the queue open.** Params stay, the preview shrinks
   no lower than 160, and the window stays on the screen. Task 2 pins the numbers;
   Task 4's hand check runs it at a scaled resolution.
3. **Profile switches restore the right image.** Each profile gets its own
   previewed image back. A path the new profile's scan doesn't list is dropped
   once, and never retried or carried into another profile. Task 5.
4. **The window at its new minimum.** At 700pt, with the pills compact, every
   toolbar control stays on the toolbar and nothing draws over anything else.
   Task 1 measures it; Task 4's hand check confirms it.
5. **Show Parameters near the screen's right edge.** The window grows leftward,
   stays inside the visible frame, and the command is disabled when even the
   full screen can't fit params. Task 2 pins the frame arithmetic.

---

### Task 1: Spike the split view and the window's growth (throwaway)

**Files:** a probe app under
`/private/tmp/claude-501/s/319573938625/scratchpad/spike-b10a/`, never the repo.
Launch it with environment variables, not arguments (see the PR 1 probes).

- [ ] **Step 1: Build a probe** with `HStack { params 350 | Divider | HSplitView { preview minWidth 320 | gallery 160…500 } }`,
  an `.inspector` with `inspectorColumnWidth(min: 300, ideal: 360, max: 520)`, and
  a `WindowAccessor`-style background view that walks up the superviews from the
  gallery pane.
- [ ] **Step 2: Answer, in the ledger, one line each:**
  1. What hosts `HSplitView`: a bare `NSSplitView`, or one under an
     `NSSplitViewController`? Where do holding priorities take effect:
     `setHoldingPriority(_:forSubviewAt:)` or `splitViewItems[i].holdingPriority`?
  2. The divider's thickness (`dividerThickness`). `PaneLayout.splitDivider` uses it.
  3. Do `didResizeSubviewsNotification`s from a mouse drag of the divider keep the
     split's width? Do live resize and a params toggle change it? Check
     VoiceOver too: VO-Shift-Space on the splitter, then VO-Left Arrow. If you can't
     drive VoiceOver, note it for the user's W1-R7 hand check.
  4. Opening the inspector when the row's `minWidth` would be violated: does the
     window grow by exactly the shortfall, or by the inspector's ideal width?
     Near the screen's right edge, does AppKit keep the window on screen, or
     does it run off?
  5. Does `.frame(minWidth:)` on the split's preview pane update the split when
     the value changes (the queue-open yield)?
  6. At a 700pt window with the pills compact, does every toolbar control stay
     on the toolbar, with nothing drawn over anything else? If not, measure the
     narrowest width where it does, and rule `windowMinWidth` up to it.
- [ ] **Step 3: Rule on any answer that changes a later task** (for example,
  "the window runs off screen, so Task 4 clamps the frame after the queue
  opens"). No commit.

### Task 2: Pane-row arithmetic (pure)

**Files:**
- Create: `App/PaneLayout.swift`
- Test: `Tests/PaneLayoutTests.swift`

**Interfaces:**
- Produces: `nonisolated enum PaneLayout` with:
  - constants `params: CGFloat = 350`, `paramsDivider: CGFloat = 1`,
    `previewMin: CGFloat = 320`, `previewFloor: CGFloat = 160`,
    `galleryMin: CGFloat = 160`, `galleryMax: CGFloat = 500`,
    `splitDivider: CGFloat` (Task 1's value), `inspectorMin: CGFloat = 300`;
  - `static func previewMinWidth(params: Bool, queueOpen: Bool, screenWidth: CGFloat?) -> CGFloat`:
    320, except with params and the queue open, when it is
    `screenWidth − inspectorMin − params − paramsDivider − splitDivider − galleryMin`
    clamped to `previewFloor...previewMin`. A nil screen is unlimited;
  - `static func minRowWidth(params: Bool, queueOpen: Bool, screenWidth: CGFloat?) -> CGFloat`:
    params and its divider (if any) + `previewMinWidth` + `splitDivider` + `galleryMin`;
  - `static let windowMinWidth: CGFloat = 700` (user decision; Task 1 may
    raise it to the toolbar's measured width);
  - `static func paramsVisible(preference: Bool, rowWidth: CGFloat, queueOpen: Bool, screenWidth: CGFloat?) -> Bool`:
    false without the preference. With it, true when `rowWidth` is 0 (not yet
    measured) or `rowWidth + 0.5 >= minRowWidth(params: true, …)`;
  - `static func rowFrameMinWidth(paramsVisible: Bool, queueOpen: Bool, screenWidth: CGFloat?) -> CGFloat`:
    with the queue open and params showing, `minRowWidth(params: true, …)`,
    so opening the queue grows the window instead of hiding params. Otherwise
    `minRowWidth(params: false, …)` (481, under the scene's 700pt window
    minimum), so the user can narrow the window past params;
  - `static func frameToShowParams(windowFrame: CGRect, rowWidth: CGFloat, queueOpen: Bool, visibleFrame: CGRect) -> CGRect?`:
    unchanged when params already fit; otherwise wider by the shortfall,
    shifted left to stay inside `visibleFrame`. Nil when the width needed is
    more than `visibleFrame.width`.

- [ ] **Step 1: Write the failing tests** (with a 1pt `splitDivider`; adjust the
  sums if Task 1 found another thickness):

```swift
@Test func theWindowMinimumIsAHalfScreenTile() { #expect(PaneLayout.windowMinWidth == 700) }
@Test func paramsNeedTheFullRow() {
    #expect(PaneLayout.minRowWidth(params: true, queueOpen: false, screenWidth: 1512) == 832)
}
@Test func onATightScreenThePreviewYieldsForTheQueue() {
    #expect(PaneLayout.previewMinWidth(params: true, queueOpen: true, screenWidth: 1024) == 212)
    #expect(PaneLayout.minRowWidth(params: true, queueOpen: true, screenWidth: 1024) == 724)
}
@Test func thePreviewNeverYieldsPastItsFloor() {
    #expect(PaneLayout.previewMinWidth(params: true, queueOpen: true, screenWidth: 900) == 160)
}
@Test func thePreviewKeepsItsMinimumWithoutTheQueueOrParams() {
    #expect(PaneLayout.previewMinWidth(params: true, queueOpen: false, screenWidth: 1024) == 320)
    #expect(PaneLayout.previewMinWidth(params: false, queueOpen: true, screenWidth: 1024) == 320)
}
@Test func paramsShowFromTheThreshold() {
    #expect(!PaneLayout.paramsVisible(preference: true, rowWidth: 831, queueOpen: false, screenWidth: 1512))
    #expect(PaneLayout.paramsVisible(preference: true, rowWidth: 831.5, queueOpen: false, screenWidth: 1512))
    #expect(!PaneLayout.paramsVisible(preference: false, rowWidth: 2000, queueOpen: false, screenWidth: 1512))
    #expect(PaneLayout.paramsVisible(preference: true, rowWidth: 0, queueOpen: false, screenWidth: nil))
}
@Test func theQueueKeepsParamsOnATightScreen() {
    #expect(PaneLayout.paramsVisible(preference: true, rowWidth: 724, queueOpen: true, screenWidth: 1024))
}
@Test func onlyAnOpenQueueHoldsTheRowWideEnoughForParams() {
    #expect(PaneLayout.rowFrameMinWidth(paramsVisible: true, queueOpen: true, screenWidth: 1512) == 832)
    #expect(PaneLayout.rowFrameMinWidth(paramsVisible: true, queueOpen: false, screenWidth: 1512) == 481)
    #expect(PaneLayout.rowFrameMinWidth(paramsVisible: false, queueOpen: true, screenWidth: 1512) == 481)
}
@Test func showingParamsGrowsByTheShortfall() {
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 900)
    let frame = CGRect(x: 100, y: 0, width: 600, height: 800)
    #expect(PaneLayout.frameToShowParams(windowFrame: frame, rowWidth: 600, queueOpen: false, visibleFrame: visible)
        == CGRect(x: 100, y: 0, width: 832, height: 800))
}
@Test func showingParamsAtTheRightEdgeGrowsLeftward() {
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 900)
    let frame = CGRect(x: 1000, y: 0, width: 512, height: 800)
    #expect(PaneLayout.frameToShowParams(windowFrame: frame, rowWidth: 512, queueOpen: false, visibleFrame: visible)?
        .maxX == 1512)
}
@Test func showingParamsLeavesAWideEnoughWindowAlone() {
    let frame = CGRect(x: 0, y: 0, width: 1400, height: 900)
    #expect(PaneLayout.frameToShowParams(windowFrame: frame, rowWidth: 1400, queueOpen: false,
        visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 900)) == frame)
}
@Test func showingParamsIsImpossibleOnAScreenTooNarrow() {
    #expect(PaneLayout.frameToShowParams(windowFrame: CGRect(x: 0, y: 0, width: 600, height: 600), rowWidth: 600,
        queueOpen: false, visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 600)) == nil)
}
```

- [ ] **Step 2: Run them, watch them fail.** `xcodegen generate` first (new test
  file; revert the scheme diff).
  Run: `xcodebuild … test -only-testing:"MLXBits Image StudioTests/PaneLayoutTests"`
  Expected: build failure, `PaneLayout` not found.
- [ ] **Step 3: Implement `PaneLayout`.** `nonisolated` on the enum.
- [ ] **Step 4: Run them.** Expected: all pass.
- [ ] **Step 5: Commit.** `feat: the pane row's widths in one place (HIG-W1-05)`.

### Task 3: The split view and its width hook

**Files:**
- Create: `Views/Shared/SplitViewHook.swift`
- Test: `Tests/SplitViewHookTests.swift`
- Modify: `App/ContentView.swift`: `mainContent` and the gallery-width state
  (lines ~23–27, ~95–103, ~302–359, ~465, ~545–613).

**Interfaces:**
- Consumes: `PaneLayout` (Task 2).
- Produces:
  - `nonisolated enum SplitWidth`:
    - `static func dividerPosition(splitWidth: CGFloat, galleryWidth: CGFloat, dividerThickness: CGFloat) -> CGFloat`,
      which is `splitWidth − galleryWidth − dividerThickness`;
    - `static func isUserMove(previousSplitWidth: CGFloat?, splitWidth: CGFloat, settingPosition: Bool) -> Bool`:
      false while setting the position or with no previous width. Otherwise, true
      when the two widths differ by less than 0.5;
    - `static func savable(_ width: CGFloat) -> Double`, clamped to
      `PaneLayout.galleryMin...galleryMax`.
  - `struct SplitViewHook: NSViewRepresentable`, `init(savedGalleryWidth: Binding<Double>)`.
    Placed as a `.background` of the gallery pane.

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func theDividerSitsTheGalleryWidthFromTheEnd() {
    #expect(SplitWidth.dividerPosition(splitWidth: 1000, galleryWidth: 260, dividerThickness: 1) == 739)
}
@Test func aDividerMoveKeepsTheSplitWidth() {
    #expect(SplitWidth.isUserMove(previousSplitWidth: 1000, splitWidth: 1000.2, settingPosition: false))
}
@Test func aResizeOrToggleChangesTheSplitWidth() {
    #expect(!SplitWidth.isUserMove(previousSplitWidth: 1000, splitWidth: 649, settingPosition: false))
}
@Test func theHooksOwnRestoreIsNotSaved() {
    #expect(!SplitWidth.isUserMove(previousSplitWidth: 1000, splitWidth: 1000, settingPosition: true))
    #expect(!SplitWidth.isUserMove(previousSplitWidth: nil, splitWidth: 1000, settingPosition: false))
}
@Test func aSavedWidthStaysInTheGalleryRange() {
    #expect(SplitWidth.savable(90) == 160)
    #expect(SplitWidth.savable(700) == 500)
    #expect(SplitWidth.savable(312) == 312)
}
```

- [ ] **Step 2: Run them, watch them fail** (`xcodegen generate` first). Expected:
  `SplitWidth` not found.
- [ ] **Step 3: Implement `SplitWidth` and `SplitViewHook`.** The hook's view finds
  the nearest ancestor `NSSplitView` once it is in a window. Then:
  - it sets holding priorities, gallery 260 and preview 250, by whichever API
    Task 1 found;
  - after the first layout with a non-zero width, it restores the saved width once
    with `setPosition(dividerPosition(…), ofDividerAt: 0)`, inside a
    `settingPosition` flag;
  - it observes `NSSplitView.didResizeSubviewsNotification` for that split. On
    `isUserMove`, it writes `savable(gallery subview width)` to the binding.
    Either way it then stores the split's width as the previous width.

  Keep the observer token in the coordinator and remove it in `dismantleNSView`.
  No hit-testing: `hitTest` returns nil, as `WindowAccessor`'s view does.
- [ ] **Step 4: Swap the row in `ContentView`.** `mainContent`'s pane row
  becomes:
  - `paramsPane` + `Divider`, while params show;
  - then `HSplitView { previewPane; galleryPane }`. The preview gets
    `.frame(minWidth: PaneLayout.previewMinWidth(…))` and the gallery
    `.frame(minWidth: PaneLayout.galleryMin, maxWidth: PaneLayout.galleryMax)`
    with `.background(SplitViewHook(savedGalleryWidth: $savedGalleryWidth))`.
  - The banners' `safeAreaInset` becomes a `VStack(spacing: 0) { banners; paneRow }`.
    The `.inspector` stays attached outside that `VStack`, so the queue still
    runs the window's full height.
  - Delete `galleryWidth`, `galleryDragBase`, `clampedGalleryWidth`,
    `galleryWidthStep`, `minGalleryWidth`, `paneRowMinWidth`, the `DragGesture`
    overlay, the `NSCursor` push/pop and the `onAppear` width copy. Keep
    `@AppStorage("galleryPanelWidth")`: its key is on disk.
  - Params visibility stays `showingParams` until Task 4.
- [ ] **Step 5: Lint, build, full suite.** Expected: lint clean, 0 warnings, all pass.
- [ ] **Step 6: Commit.** `feat: the preview and gallery sit in a system split view that keeps its width (HIG-W1-01, HIG-W7-10)`.

### Task 4: Adaptive width and the window's default frame

**Files:**
- Create: `App/MainWindowFrame.swift`
- Modify: `App/ContentView.swift`, `App/MenuBarActions.swift`,
  `App/MainWindowCommands.swift`, `App/MLXBitsImageStudioApp.swift`

**Interfaces:**
- Consumes: `PaneLayout` (Task 2).
- Produces:
  - `@Observable final class MainWindowFrame`, attached the way
    `WindowSheetObserver` is (`attach(to: NSWindow)` from the existing
    `WindowAccessor`):
    - `private(set) var visibleFrame: CGRect?`, the screen's visible frame,
      refreshed on `NSWindow.didChangeScreenNotification`;
    - `var frame: CGRect?`, read from the window when asked;
    - `func setFrame(_ rect: CGRect)`, animated.
  - `MainWindowActions.canToggleParams: Bool`.

- [ ] **Step 1: Derive visibility in `ContentView`.**
  - `@State private var windowFrame = MainWindowFrame()`, attached in the existing
    `WindowAccessor` closure next to `windowSheets`.
  - `showingParams` becomes the user's preference.
  - `paramsVisible` is `PaneLayout.paramsVisible(preference: showingParams, rowWidth: contentWidth, queueOpen: showingQueue, screenWidth: windowFrame.visibleFrame?.width)`.
  - `contentWidth` measures the pane row, not the window. The row's
    `.frame(minWidth:)` is `PaneLayout.rowFrameMinWidth(…)`.
  - Everything that reads "params show" reads `paramsVisible`: the row, the
    toolbar's title and tooltip, and `MainWindowActions.showingParams`. That
    covers View ▸ Show/Hide Parameters and `GenerateCommands.paneIsFree`.
- [ ] **Step 2: One function shows or hides params.**
  `private func toggleParams()`:
  - hides when `paramsVisible`;
  - otherwise asks `PaneLayout.frameToShowParams`, and does nothing on nil.
    Otherwise it sets `showingParams = true` and, if the frame differs,
    `windowFrame.setFrame`.

  `canToggleParams` is `paramsVisible || frameToShowParams(…) != nil`. The menu item
  and the toolbar button take `.disabled(!canToggleParams)`. `replay`'s
  "show the form" branch calls the same reveal path.
- [ ] **Step 3: The window.**
  - The scene's `.frame(minWidth: 900, minHeight: 600)` becomes
    `.frame(minWidth: PaneLayout.windowMinWidth, minHeight: 600)`.
  - The main `Window` gets `.defaultSize(width: 1400, height: 900)` and
    `.defaultPosition(.center)`.
  - If Task 1 found that the window runs off screen when the queue opens, clamp it
    on `showingQueue`'s change with the same leftward shift, and ledger it.
- [ ] **Step 4: Lint, build, full suite.** Expected: clean, all pass.
- [ ] **Step 5: Hand checks for the user** (add to the PR body):
  - with the queue closed, drag the window narrower: params hide at the threshold
    and come back when it widens, unless hidden by hand;
  - Show Parameters on a narrow window at the right edge of the screen;
  - at the 700pt minimum, every toolbar control is still there and nothing overlaps;
  - on a 1024-wide scaled display with params showing, open the queue: params
    stay, the preview shrinks, and the window stays on screen;
  - first launch (delete the window's saved frame): 1400×900, centred.
- [ ] **Step 6: Commit.** `feat: the window narrows past the parameters and opens at 1400×900 (HIG-W1-04, HIG-W1-05, HIG-W1-07)`.

### Task 5: Restoration

**Files:**
- Create: `App/PreviewRestore.swift`
- Test: `Tests/PreviewRestoreTests.swift`; extend `Tests/ModelManagerRouterTests.swift`
- Modify: `App/ContentView.swift`, `Stores/ModelManagerRouter.swift`,
  `Views/Settings/SettingsView.swift`

**Interfaces:**
- Produces:
  - `ModelManagerRouter.Item.storageValue: String`:
    - `"model:<rawValue>"` for `.model(v)`;
    - otherwise `"custom"`, `"seedVR2"` or `"gemma"`.
  - `init?(storageValue: String)` reverses it, returning nil for anything it
    doesn't know. It reads a model through `item(for:)`, so `"model:custom"`
    reads as `.custom`.
  - `ModelManagerRouter.init(defaults: UserDefaults = .standard)`: it restores
    `selection` from key `"modelsWindowSelection"` and saves it in
    `selection`'s `didSet`.
  - `nonisolated enum PreviewRestore`:
    - `static func key(profileID: UUID) -> String`, which is
      `"previewedImage.\(profileID.uuidString)"`;
    - `static func outcome(stored: String?, scannedPaths: Set<String>) -> Outcome`,
      where `Outcome` is `.none`, `.select(String)` or `.drop`.

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func everyEntryRoundTrips() {
    let items: [ModelManagerRouter.Item] = FluxModelVariant.allCases.map(ModelManagerRouter.item(for:))
        + [.custom, .seedVR2, .gemma]
    for item in items { #expect(ModelManagerRouter.Item(storageValue: item.storageValue) == item) }
}
@Test func aStoredCustomModelReadsAsTheCustomEntry() {
    #expect(ModelManagerRouter.Item(storageValue: "model:custom") == .custom)
}
@Test func anUnknownEntryReadsAsNothing() {
    #expect(ModelManagerRouter.Item(storageValue: "model:retired-model") == nil)
    #expect(ModelManagerRouter.Item(storageValue: "") == nil)
}
@Test func eachProfileHasItsOwnPreviewKey() {
    #expect(PreviewRestore.key(profileID: UUID()) != PreviewRestore.key(profileID: UUID()))
}
@Test func aListedPathIsSelected() {
    #expect(PreviewRestore.outcome(stored: "/a.png", scannedPaths: ["/a.png"]) == .select("/a.png"))
}
@Test func anUnlistedPathIsDropped() {
    #expect(PreviewRestore.outcome(stored: "/gone.png", scannedPaths: ["/a.png"]) == .drop)
}
@Test func nothingStoredRestoresNothing() {
    #expect(PreviewRestore.outcome(stored: nil, scannedPaths: ["/a.png"]) == .none)
}
```

- [ ] **Step 2: Run them, watch them fail** (`xcodegen generate` first).
- [ ] **Step 3: Implement.**
  - Router: as in Interfaces. The App's `ModelManagerRouter()` call stays as it is.
  - `SettingsView.selectedTab` becomes
    `@AppStorage("settingsTab") … = .generation`.
  - `ContentView.showingParams` becomes `@SceneStorage("showingParams") … = true`.
  - The previewed image:
    - on `selectedGalleryItem?.path`'s change, write it (or remove the key, for
      nil) under `PreviewRestore.key(profileID:)` for `profiles.activeProfileID`;
    - in `onAppear`, set `pendingSelectPath` to the stored path and set
      `restoringPreview = true`;
    - when `gallery.isScanning` goes from true to false while `restoringPreview`,
      apply `outcome`. `.select` is already handled by the existing `gallery.items`
      handler. On `.drop`, remove the key and clear `pendingSelectPath` if it
      still holds that path. Then set `restoringPreview = false`.

    A notification click's `showImage` still wins: it replaces
    `pendingSelectPath`.
- [ ] **Step 4: Run the tests, then lint, build and the full suite.** Expected: all pass.
- [ ] **Step 5: Hand checks for the user:**
  - quit and relaunch: params hidden or shown as left, the same image previewed,
    Settings on the same tab, Models on the same entry;
  - switch profiles both ways: each shows its own image;
  - delete the previewed image in Finder, then relaunch: no image, and no
    reselection later.
- [ ] **Step 6: Commit.** `feat: the main window, Settings and Models restore where they were (HIG-W1-06)`.

### Task 6: Bookkeeping

**Files:** `docs/audits/2026-12-hig-audit.md`, `AGENTS.md`, the spec.

- [ ] **Step 1: Audit.**
  - Mark HIG-W1-01, -05, -06, -07 and HIG-W7-10 "**Fixed in #NNN**".
  - Reclass HIG-W1-04 as Intentional: params stay a fixed column that hides,
    not a sidebar.
  - Update the B10 batch row (17 of 17), the status line and the runtime rows
    W1-R3 to R7 with the PR 2 expectations.
- [ ] **Step 2: AGENTS.md.** In "Params panel width budget", name
  `PaneLayout` as the home of the pane widths, and say the panel hides itself
  below the params threshold instead of clipping.
- [ ] **Step 3: Commit.** `docs: B10a rows fixed in the HIG audit`.

Then a fresh-subagent review of the whole branch, CodeRabbit, and the PR (with
the `pr` skill). After the PR is up, swap its number into the `#NNN`s.
