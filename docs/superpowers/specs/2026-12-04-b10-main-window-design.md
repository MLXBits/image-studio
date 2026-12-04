# B10: main window structure and the Liquid Glass toolbar

HIG audit batch B10 (`docs/audits/2026-12-hig-audit.md`), 17 findings. Decided
2026-12-04.

## Why

The main window was built before macOS 26. The audit found two problems that most
of its other window rows come from:

- **The panes are hand-built.** An `HStack` holds a `DragGesture` divider and
  `NSCursor` push/pop. It has no system split behaviour, and VoiceOver can't
  find it or resize it.
- **There are two bands of chrome.** An opaque `.bar` control strip sits under the
  glass toolbar and takes about 44pt of height.

B10 replaces both with system parts: a split view for the panes, and the toolbar
for the controls. With those in place, the smaller rows (restoration, sizing,
title, banners, prominent buttons) become one-line fixes.

## Goals

- Close the B10 rows in the audit: HIG-W1-01, -02, -04, -05, -06, -07, -17, -19;
  HIG-W3-01, -02, -04, -05, -06, -07, -10, -12; HIG-W7-10.
- Use one glass toolbar that carries everything the control bar holds today, and
  give the vertical space back to the content.
- Let the window tile to half a 13"/14" laptop screen.

## Non-goals

- **Hiding the gallery.** The gallery stays resizable but can't be hidden. This
  is the user's decision. HIG-W1-04 is reclassed as Intentional, and its
  "collapse when space is tight" part is met by auto-collapsing params.
- **Moving params to the trailing side.** Since #161 the queue holds the
  window's one `.inspector` slot.
- **Changing the params pane's width.** It stays at 350pt fixed (HIG-W1-03,
  Intentional), with the 305pt row budget.
- **The viewer and Compare.** Those are B11.

## Anti-goals

These would count as failures even if the change otherwise works:

- The model button losing its second line (precision, RAM fit, download size,
  warm GB). The user relies on it.
- The params pane's rows clipping. If any change touches the params column's
  width or padding, measure it against the 305pt budget (AGENTS.md).
- A regression in window-resize performance. `clampedGalleryWidth` stepped its
  width because each gallery width change reflows the `NSCollectionView` grid.

## Approaches considered

**Params column placement.**
- **Chosen:** keep it leading and stop borrowing sidebar idioms.
- **Rejected:** a trailing `.inspector`. The queue already uses that slot.
- **Rejected:** a `NavigationSplitView` sidebar. It would draw params as a
  floating glass sidebar, which is the idiom we're dropping.

**Split view for preview|gallery.** Only this divider resizes. Params stays a
fixed column beside it, behind a static `Divider`.

1. **Chosen: `HSplitView` plus a small AppKit hook.** A spike confirmed:
   - SwiftUI backs `HSplitView` with an `NSSplitViewController`.
   - The divider is an AXSplitter with an adjustable value, which closes
     HIG-W7-10 for VoiceOver and Switch Control.
   - The 160/500 frame limits hold.
   - It works next to the queue inspector.

   It has two gaps out of the box. It ignores `idealWidth`, so it opens 50/50.
   And its panes share equal holding priority, so the gallery grows with the
   window. The hook fixes both: it finds the enclosing `NSSplitView` and its
   `NSSplitViewController` delegate once, sets the gallery item's
   `holdingPriority` above the preview's (260 against 250), and calls
   `setPosition` to restore the saved width. SwiftUI kept both settings through
   params toggles, window resizes and opening the inspector.
2. **Rejected: `NSSplitViewController` in a representable.** It has autosave
   and collapse built in. But each pane becomes its own `NSHostingController`,
   so ContentView would have to re-inject about 15 environment stores and push
   new root views on every update.
3. **Rejected: `NavigationSplitView`.** It has the sidebar problem above. Its
   flexible column is also the trailing one, which would put the preview and
   gallery in the wrong order.

**Model button placement.**
- **Chosen: the toolbar's leading group.** It stays visible when params is
  hidden.
- **Rejected:** the top of the params pane. It would be hidden whenever params
  is, and its 320pt maximum is over the 305pt budget.

**Model button control.**
- **Chosen: keep the custom two-line label** (user decision): a main button that
  opens the Models window, plus a chevron `Menu`, as today, restyled for the
  toolbar.
- **Rejected:** `Menu(primaryAction:)`, which the audit suggested. The mockup
  showed that a toolbar `Menu` draws a single line of title and drops the
  caption.

## Design

Two PRs. *Builder's call, flagged:* the toolbar PR (B10b) lands **first**.

- Once the control bar is gone, the structure PR can drop the window minimum
  without the old bar colliding at 490pt (it already collides at 900,
  HIG-W1-19).
- B10b keeps today's hand-built pane row and its `safeAreaInset` banners, which
  draw correctly over an `HStack`.
- B10a moves the banners into the `VStack` when it swaps in `HSplitView`.

The section names keep the audit's A/B labels.

### B10a: structure (second PR)

**Panes** (HIG-W1-01, HIG-W7-10).
- The `mainContent` row becomes: params (fixed 350) + `Divider` +
  `HSplitView { preview, gallery }`.
- Preview: `minWidth: 320`. Gallery: `minWidth: 160, maxWidth: 500`.
- Delete the `DragGesture` overlay, the `NSCursor` push/pop and
  `galleryDragBase`.
- The split hook (`Views/Shared/SplitViewHook.swift`) does three things:
  - gives the panes their limits and holding priorities on the split view
    controller's items. SwiftUI hosts `HSplitView` under an
    `NSSplitViewController`, which throws on `setHoldingPriority(_:forSubviewAt:)`,
    and SwiftUI's own `maxWidth` isn't enforced on VoiceOver or programmatic
    moves. The gallery holds its width (260 against the preview's 250), so a
    window resize goes to the preview. AppKit keeps the chosen width through a
    squeeze and gives it back when the room returns;
  - restores `savedGalleryWidth` once, after first layout. `setPosition` takes
    the divider's position, not the gallery's width: pass the split's width less
    the saved width and the divider's thickness;
  - saves the gallery width **only when the user moves the divider**. PR 2's
    spike found that `NSSplitView.didResizeSubviewsNotification` can't tell on its
    own: every window resize and params toggle posts a same-width notification as
    the panes settle, the queue's animation moves the divider at a fixed width,
    and a minimum change does too (decided in PR 2, replacing the "split width
    unchanged" rule planned first). So:
    - **mouse:** a local mouse-down monitor whose hit view is the split view
      itself (the divider) starts a drag; the gallery's width is saved once the
      button is up (the split's own tracking loop swallows the mouse-up);
    - **VoiceOver or Switch Control:** while one runs, a notification that keeps
      the split's width, outside live resize, the hook's own moves and a 0.5s
      settle after any width or minimum change, is the user's move.
    Otherwise a width forced by the inspector or a narrow window would overwrite
    the user's preference.
- If the hook can't find the split view, fall back silently to plain
  `HSplitView` behaviour.
- `clampedGalleryWidth` and `galleryWidthStep` go away. If resizing gets slow
  again, measure first and fix it at the split.

**Params affordances** (HIG-W1-02). *Lands in B10b, the first PR, because it is
the toolbar's own item.*
- The toggle's glyph becomes `slider.horizontal.3`.
- The shortcut moves from ⌃⌘S (the system's Show Sidebar) to **⌥⌘P**, which is
  free. Update `KeyboardShortcutCatalog.toggleParams`, its tests and the
  Keyboard Shortcuts window.

**Adaptive width** (HIG-W1-05, the collapse part of HIG-W1-04).
- The window minimum is **700pt** (user decision, 2026-12-04, replacing the
  params-hidden row's ≈490pt). It fits a half-screen tile on every current
  MacBook at default scaling (735pt on a 13" or 15" Air, 756pt on a 14" Pro) and
  leaves the toolbar room for its controls. The app is meant for a full screen or
  a second display, not a side view. Measured in PR 2's spike: at 700pt the idle
  and running toolbars fit; a fixed seed or the residency pills need 740pt, all of
  them with a running queue 960pt. Below that the system moves the trailing
  items (queue, profile) into the toolbar's » menu. 700 stays, since 740 would
  lose the 13" Air's half tile (735pt). Today it is a constant 900pt (`MLXBitsImageStudioApp.swift`, the
  `.frame(minWidth: 900, …)`).
- Params is visible when **both** of these are true:
  - the user's `showingParams` preference is on;
  - the content is wide enough for params, preview and gallery at their minimums
    (about 832pt).
- Narrowing the window hides params automatically. Widening it brings params
  back, unless the user hid them.
- *Builder's call, flagged:* choosing Show Parameters when the window is too
  narrow widens the window by the shortfall, clamped to the screen's visible
  frame. If the screen can't fit params, the command is disabled, in the menu
  bar and on the toolbar (decided while planning PR 2). The View menu and
  toolbar titles follow what is actually visible.
- **The queue never hides params** (user decision). The fit test measures the
  window's width without the inspector. Opening the queue grows the window by
  the inspector's width, as today.
  - If the screen can't fit the wider window, the queue takes the squeeze
    first, down to its minimum column width. The builder may lower that from
    300 if the drawer still reads well narrower. As built: AppKit sizes the
    window for the queue's *ideal* width, so the ideal is the room left beside
    the row, 300–360pt (`PaneLayout.inspectorIdealWidth`).
  - Params stays visible even then.
  - Only the user narrowing the window auto-hides params, with the queue closed:
    with it open, params hold the window wide.
  - **The preview yields on a tight screen** (user decision, 2026-12-04). On a
    screen too narrow even for params, preview and gallery at their minimums plus
    the queue at its minimum (about 1,130pt; a 1024pt scaled display), the
    preview's 320pt minimum gives way while the queue is open, down to a 160pt
    floor. Params stay. Rejected: hiding params while the queue is open there.

**Restoration** (HIG-W1-06).
- `showingParams`: `@AppStorage` (decided in PR 2 review: macOS discards `@SceneStorage` at a quit unless the user keeps windows, and the main scene is a single `Window`).
- The Settings tab: `@AppStorage`.
- `ModelManagerRouter.selection`: persisted. Encoding `Item` is the builder's
  call.
- The previewed gallery item. *Builder's call, flagged:* persist its path
  **per profile**, in `UserDefaults` under a key carrying the profile ID (`@AppStorage` can't take a key computed per instance; it is the same store). Each profile has its
  own library, and `ContentView` is rebuilt with `.id(profiles.activeProfileID)`
  on a switch.
  - Restore it at launch and after a profile switch, both from the rebuilt
    view's appear.
  - Reselect it after the first scan through the existing `pendingSelectPath`
    flow.
  - Drop the stored path only if that profile's own scan doesn't list it.

**Size and title** (HIG-W1-07, HIG-W1-17). *The title change lands in B10b,
the first PR, with the toolbar.*
- `.defaultSize(width: 1400, height: 900)` and `.defaultPosition(.center)` on the
  main `Window`.
- `.toolbar(removing: .title)`. The scene keeps its name for the Window menu and
  Mission Control. The toolbar needs the width.

### B10b: toolbar (first PR)

**First, the model-change observers move.** Today the `.onChange` chain on
`params.model`, `customBaseModel`, `customModelRepo`, `currentSelection.key` and
`gallery.cullRevision` is attached to `headerModelButton`. So is
`.focusedSceneValue(\.modelSwitch)` inside `ModelButton`. All of these move onto
the window body before the button moves. A toolbar item's view is torn down while
the viewer hides the toolbar, and the observers must keep firing then (for
example, Apply Settings from the viewer).

The `topControlBar` strip is removed. It is replaced by `.toolbar(id: "main")`.
The layout below is the one the user settled on during the hand checks; it moved
Generate back to the centre and the queue to the trailing end:

```
[params] [▣ Model name   ⏏ ⌄]    [Generate][⌄] [Fixed Seed ✕] [ComfyUI ⏏] [LLM ⏏]    [⇩] [Notepad] | [Profile ▾] | [Queue]
          Q8 · ~18 GB · warm          .principal (centre)                                .primaryAction (trailing)
 .navigation, not customizable
```

- **Leading, `.navigation`, `customizationBehavior(.disabled)`:**
  - The params toggle, in its own glass (`.sharedBackgroundVisibility(.hidden)`,
    `.buttonStyle(.glass)`). A `ToolbarSpacer` doesn't split navigation items
    when the neighbour is a custom view, as the model button is.
  - `ModelButton`, built like the residency pills: a leading icon and the
    two-line label (one button, opening the Models window, with a hover fill),
    then eject and the chevron menu, rightmost, as compact icon buttons. Its fill, divider
    and warm halo are gone: a rectangle inside the glass capsule looked wrong.
    The leading icon carries the warm state: `memorychip` in outline when cold,
    pulsing while loading, `memorychip.fill` in the accent when warm, and the
    ComfyUI pill's `server.rack` on ComfyUI routes. A toolbar item shows one
    tooltip (the first `.help` in it), so each pill sets its own.
- **Centre, `.principal`:**
  - Generate and its batch chevron, as **one** item, so the centred group's
    spacing never separates them. The item has no shared background: each
    control draws its own glass (see Generate below).
  - The fixed-seed pill, only while a seed is fixed.
  - The ComfyUI and LM Studio residency pills, as separate items, each added only
    while it shows, with a fixed spacer before each pill. The pills drop their own
    capsule backgrounds; the glass draws one.
- **Trailing, `.primaryAction`, in this order:**
  1. Update. DMG release builds only, and only when an update is available. A
     monochrome `arrow.down` with `.badge`, no tint (HIG-W3-05).
  2. Notepad.
  3. `ToolbarSpacer(.fixed)`.
  4. Profile menu.
  5. `ToolbarSpacer(.fixed)`.
  6. Queue status, beside the inspector it opens. Idle, the icon alone; running,
     the progress readout at its anchored width.
- **Removed:** the gear (HIG-W3-04; ⌘, stays) and the heart (HIG-W3-05; the app
  menu item and the one-time nudge stay).
- **Generate** (HIG-W3-02, HIG-W3-06, and HIG-W8-01's Generate site):
  - A plain `Button` with `.buttonStyle(.glassProminent)` and
    `.tint(.accentColor)`, which follows the user's system accent. Only a plain
    button takes the prominent style: a toolbar `Menu(primaryAction:)` is drawn
    as an untinted segmented control.
  - Beside it, a round glass chevron `Menu` with the batch counts, while the seed
    is random. Each count queues a batch of random seeds, as Generate ▸ Generate
    Batch does; the size Settings picks shows ⌥⌘↵.
  - Why no shared capsule: the toolbar draws a disabled Generate plain and merges
    it with its neighbour, and enabling it split the capsule in an animation
    drawn in the system's default tint (a blue flash). A spacer stopped the
    merge, but `.principal` spacers render far wider than `.fixed` suggests.
  - The label is "Generate", or "Add to Queue" while a job runs, matching the
    Generate menu's title logic (`GenerateTitle`).
  - The shortcut goes in `.help` and the menu only, never in the label.
  - The disabled state and its reason come from today's `generateBlock`
    (`.help` and `.accessibilityHint`).
  - Generate stops using `BatchMenuButton` (the `NSButton`) and the
    white-on-accent drawing. *Builder's call, flagged:* the type stays. Scenario's
    "Queue N" (`ScenarioBatchQueue.swift`) still uses it, and that HIG-W8-01 site
    belongs to B14.
- **Customization** (HIG-W3-07): every item has an `id`. The leading items and
  Generate can't be customized; the rest can.
- **Narrow widths** (HIG-W1-19): the system » overflow. At about 760pt the
  system overflows trailing items first, so Generate and Profile can land in ».
  The user accepted this as an edge case; ⌘↩ and the Generate menu still work.
  Don't build custom overflow handling.
- **Banners** (HIG-W3-12):
  - `ToolchainBanner`, `MissingLibraryBanner`, `SaveFailureBanner` and
    `SupportNudgeBanner` move into a `VStack` **above** the pane row. Not a
    `safeAreaInset`: the spike showed `HSplitView`'s panes ignore that inset, so
    the banner drew over the gallery.
  - Draw each banner as an inline tinted row (`.fill.quaternary`, rounded), not
    `.bar`.
  - Buttons go from `.controlSize(.mini)` to at least `.small`.
  - Keep the queue inspector attached outside this stack, so it still runs the
    window's full height.
- **One prominent button** (HIG-W3-10): the preview's Cancel and the nudge's
  Leave a Tip… become `.bordered`. Cancel keeps `role: .destructive` for its red
  text.
- **Viewer:** the toolbar still hides while the full-size viewer is up (checked
  fine in the audit). Every control that moved into the toolbar must still be
  reachable from the menu bar there (HIG-W3-03 is already fixed for profiles;
  Generate and Stop are in the Generate menu).

## Constraints

- Swift 6, default `@MainActor`, zero warnings. The split hook touches AppKit on
  the main actor only.
- Every icon-only control uses `IconButtonStyle` and `.iconLabel`. Toolbar items
  are exempt from the size rule (AGENTS.md), but still need labels.
- New or reworded strings go in `Localizable.xcstrings`.
- Tests are Swift Testing and cover pure logic only. Candidates:
  - the params-fit and window-minimum arithmetic;
  - the Generate/Add to Queue label rule;
  - the shortcut catalog (⌥⌘P, no clash);
  - the router selection's persisted encoding.
- Lint gate before every commit (AGENTS.md).

## Verification

- The user checks widths by hand. These are the audit's runtime rows:
  - W1-R3 (frame restore), W1-R4 (first-launch size), W1-R5 (half-screen tile
    and Stage Manager), W1-R6 (narrow toolbar), W1-R7 (divider limits and
    VoiceOver);
  - W3 R1 (single glass layer), R2 (grouping), R4 (Customize Toolbar…),
    R5 (Generate pressed, disabled and Increase Contrast states), R12 (banner
    buttons).
- Each PR marks its rows fixed in the audit. B10a also reclasses HIG-W1-04 as
  Intentional.

## Left to the builder

- How the split hook finds its split view: a background `NSViewRepresentable`
  that walks up the view tree, or something equivalent.
- The exact params-fit threshold constant, and where the arithmetic lives.
- How `ModelManagerRouter.Item` is encoded.
- Whether queue status and the pills sit in one `.principal` group or in
  separate items, as long as they stay centred.
